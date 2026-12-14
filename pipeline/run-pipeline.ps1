<#
.SYNOPSIS
    TokoRetail ELT pipeline (guide Ch. 20 §5) - local version.
    Extract from the OLTP database -> land into raw -> transform into stg + mart.
    Every run is recorded in ops.pipeline_runs (sql\08-ops-audit.sql).

.DESCRIPTION
    Uses System.Data.SqlClient (built into Windows PowerShell) - no extra
    tools required. The same steps can be run manually in SSMS / Azure Data
    Studio: the land step is a cross-database INSERT...SELECT, the transform
    step is EXEC mart.sp_RefreshMart.

    AUDIT: one row per run (RUNNING -> SUCCESS/FAILED + key counts), so
    "when did the pipeline last run, and did it succeed?" has an answer in
    the database. The dashboard's Pipeline monitor reads the same table.
    If the audit table is missing, the pipeline still runs (with a warning).

.EXAMPLE
    .\run-pipeline.ps1
    .\run-pipeline.ps1 -Server "localhost"
    .\run-pipeline.ps1 -Server ".\SQLEXPRESS"
    .\run-pipeline.ps1 -OltpDb TokoRetail_UAT -WhDb TokoRetailDW_UAT   # UAT
#>
param(
    [string]$Server = "localhost\SQLEXPRESS",
    [string]$OltpDb = "TokoRetail",
    [string]$WhDb   = "TokoRetailDW",
    # Optional SQL authentication (default empty = Windows auth, as always).
    # CI uses these: the SQL Server container only accepts a SQL login.
    [string]$SqlUser = "",
    [string]$SqlPassword = ""
)

$ErrorActionPreference = "Stop"
if ($SqlUser) {
    $connStr = "Server=$Server;Database=$WhDb;User ID=$SqlUser;Password=$SqlPassword;TrustServerCertificate=True;"
} else {
    $connStr = "Server=$Server;Database=$WhDb;Trusted_Connection=True;TrustServerCertificate=True;"
}
$envName = if ($WhDb -like "*_UAT") { "UAT" } else { "DEV" }

function Invoke-Batch([string]$Sql) {
    $conn = New-Object System.Data.SqlClient.SqlConnection($connStr)
    try {
        $conn.Open()
        $cmd = $conn.CreateCommand()
        $cmd.CommandText = $Sql
        $cmd.CommandTimeout = 120
        [void]$cmd.ExecuteNonQuery()
    } finally { $conn.Dispose() }
}

function Invoke-Query([string]$Sql) {
    $conn = New-Object System.Data.SqlClient.SqlConnection($connStr)
    try {
        $conn.Open()
        $adapter = New-Object System.Data.SqlClient.SqlDataAdapter($Sql, $conn)
        $table = New-Object System.Data.DataTable
        [void]$adapter.Fill($table)
        return ,$table
    } finally { $conn.Dispose() }
}

function Invoke-Scalar([string]$Sql) {
    $conn = New-Object System.Data.SqlClient.SqlConnection($connStr)
    try {
        $conn.Open()
        $cmd = $conn.CreateCommand()
        $cmd.CommandText = $Sql
        $cmd.CommandTimeout = 120
        return $cmd.ExecuteScalar()
    } finally { $conn.Dispose() }
}

Write-Host "=== TOKORETAIL ELT PIPELINE ===" -ForegroundColor Cyan
Write-Host "Server: $Server  |  Source: $OltpDb  ->  Warehouse: $WhDb  |  Env: $envName`n"

# ---- Step 0: AUDIT - record this run (ops.pipeline_runs) ----
$runId = $null
try {
    $runId = Invoke-Scalar @"
INSERT INTO ops.pipeline_runs (environment, started_at, status)
VALUES (N'$envName', SYSUTCDATETIME(), N'RUNNING');
SELECT CAST(SCOPE_IDENTITY() AS INT);
"@
    Write-Host "[0/3] Audit: run #$runId recorded (RUNNING) ....... ok"
} catch {
    Write-Host "[0/3] Audit: SKIPPED - run sql\08-ops-audit.sql to enable the audit table" -ForegroundColor Yellow
}

try {
    # ---- Step 1: EXTRACT + LAND (OLTP -> raw, cross-database copy) ----
    # Truncate-load inside a transaction: idempotent, all-or-nothing.
    $landSql = @"
BEGIN TRANSACTION;
TRUNCATE TABLE raw.customers;
INSERT INTO raw.customers (customer_id, name, city, email, signup_date, segment)
SELECT customer_id, name, city, email, signup_date, segment FROM [$OltpDb].dbo.customers;

TRUNCATE TABLE raw.products;
INSERT INTO raw.products (product_id, name, category, unit_price)
SELECT product_id, name, category, unit_price FROM [$OltpDb].dbo.products;

TRUNCATE TABLE raw.orders;
INSERT INTO raw.orders (order_id, customer_id, order_date, status)
SELECT order_id, customer_id, order_date, status FROM [$OltpDb].dbo.orders;

TRUNCATE TABLE raw.order_items;
INSERT INTO raw.order_items (order_item_id, order_id, product_id, qty)
SELECT order_item_id, order_id, product_id, qty FROM [$OltpDb].dbo.order_items;
COMMIT TRANSACTION;
"@
    Invoke-Batch $landSql
    Write-Host "[1/3] Extract + land into raw ......... done" -ForegroundColor Green

    # ---- Step 2: TRANSFORM (raw -> stg -> mart) ----
    Invoke-Batch "EXEC mart.sp_RefreshMart;"
    Write-Host "[2/3] Transform into stg + mart ....... done" -ForegroundColor Green

    # ---- Step 3: VERIFY (row counts, coverage, totals) ----
    $verifySql = @"
SELECT (SELECT COUNT(*) FROM raw.orders)              AS raw_orders,
       (SELECT COUNT(*) FROM mart.fact_sales)         AS fact_rows,
       (SELECT COUNT(DISTINCT d.year * 100 + d.month)
        FROM mart.fact_sales f
        JOIN mart.dim_date d ON d.date_key = f.date_key) AS months_covered,
       (SELECT SUM(line_revenue) FROM mart.fact_sales) AS mart_revenue;
"@
    $result = Invoke-Query $verifySql
    Write-Host "[3/3] Verify:" -ForegroundColor Green
    $result | Format-Table -AutoSize

    # Close the audit row: SUCCESS + the key counts
    if ($runId) {
        $row = $result.Rows[0]
        $rev = ([decimal]$row.mart_revenue).ToString([System.Globalization.CultureInfo]::InvariantCulture)
        Invoke-Batch "UPDATE ops.pipeline_runs SET finished_at = SYSUTCDATETIME(), status = N'SUCCESS', raw_orders = $($row.raw_orders), fact_rows = $($row.fact_rows), mart_revenue = $rev WHERE run_id = $runId;"
        Write-Host "Audit: run #$runId closed as SUCCESS."
    }

    Write-Host "Pipeline complete. The mart is ready for Power BI and the web app." -ForegroundColor Cyan
} catch {
    # Close the audit row: FAILED + the error (truncated to the column size)
    if ($runId) {
        try {
            $msg = $_.Exception.Message
            if ($msg.Length -gt 400) { $msg = $msg.Substring(0, 400) }
            $msg = $msg.Replace("'", "''")
            Invoke-Batch "UPDATE ops.pipeline_runs SET finished_at = SYSUTCDATETIME(), status = N'FAILED', error_message = N'$msg' WHERE run_id = $runId;"
        } catch {
            Write-Host "Could not update the audit row: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
    Write-Host "PIPELINE FAILED: $($_.Exception.Message)" -ForegroundColor Red
    throw
}