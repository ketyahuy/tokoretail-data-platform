<#
.SYNOPSIS
    TokoRetail ELT pipeline (guide Ch. 20 §5) - local version.
    Extract from the OLTP database -> land into raw -> transform into stg + mart.

.DESCRIPTION
    Uses System.Data.SqlClient (built into Windows PowerShell) - no extra
    tools required. The same steps can be run manually in SSMS / Azure Data
    Studio: the land step is a cross-database INSERT...SELECT, the transform
    step is EXEC mart.sp_RefreshMart.

.EXAMPLE
    .\run-pipeline.ps1
    .\run-pipeline.ps1 -Server "localhost"
    .\run-pipeline.ps1 -Server ".\SQLEXPRESS"
#>
param(
    [string]$Server = "localhost\SQLEXPRESS",
    [string]$OltpDb = "TokoRetail",
    [string]$WhDb   = "TokoRetailDW"
)

$ErrorActionPreference = "Stop"
$connStr = "Server=$Server;Database=$WhDb;Trusted_Connection=True;TrustServerCertificate=True;"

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

Write-Host "=== TOKORETAIL ELT PIPELINE ===" -ForegroundColor Cyan
Write-Host "Server: $Server  |  Source: $OltpDb  ->  Warehouse: $WhDb`n"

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

Write-Host "Pipeline complete. The mart is ready for Power BI and the web app." -ForegroundColor Cyan