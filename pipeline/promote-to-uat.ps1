<#
.SYNOPSIS
    Promotes the DEV databases to UAT: BACKUP dev -> RESTORE as UAT -> verify.

.DESCRIPTION
    Real-company promotion pattern, local edition:
      1. Back up the dev OLTP + warehouse databases to .bak files
         (keeps the 5 newest per database - retention policy).
      2. Restore each backup as the UAT database, moving the files to the
         SQL Server instance default data/log folders.
      3. Verify the UAT copy: source-vs-mart revenue reconciliation,
         orphan keys, and UAT KPIs equal to dev KPIs (it is a copy).

    UAT is a FROZEN acceptance environment - never develop in it. After dev
    changes pass their tests, run this script again to refresh UAT.

    Note: real companies promote between separate servers; on one local
    SQL Server Express instance the equivalent is separate databases.

.EXAMPLE
    .\promote-to-uat.ps1
    .\promote-to-uat.ps1 -Server ".\SQLEXPRESS"
#>
param(
    [string]$Server    = "localhost\SQLEXPRESS",
    [string]$DevOltp   = "TokoRetail",
    [string]$DevWh     = "TokoRetailDW",
    [string]$UatOltp   = "TokoRetail_UAT",
    [string]$UatWh     = "TokoRetailDW_UAT",
    [string]$BackupDir = ""
)

$ErrorActionPreference = "Stop"
if (-not $BackupDir) { $BackupDir = Join-Path (Split-Path $PSScriptRoot -Parent) "backups" }
if (-not (Test-Path $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir | Out-Null }

$masterConn = "Server=$Server;Database=master;Trusted_Connection=True;TrustServerCertificate=True;Connect Timeout=60;"

function Get-Scalar([string]$ConnStr, [string]$Sql) {
    $conn = New-Object System.Data.SqlClient.SqlConnection($ConnStr)
    try {
        $conn.Open()
        $cmd = $conn.CreateCommand(); $cmd.CommandText = $Sql; $cmd.CommandTimeout = 600
        $result = $cmd.ExecuteScalar()
        # SQL NULL comes back as DBNull — PowerShell treats that object as
        # $true, so normalize it to $null (matters for the DB_ID existence checks).
        if ($result -is [System.DBNull]) { return $null }
        return $result
    } finally { $conn.Dispose() }
}

function Invoke-Batch([string]$ConnStr, [string]$Sql) {
    $conn = New-Object System.Data.SqlClient.SqlConnection($ConnStr)
    try {
        $conn.Open()
        $cmd = $conn.CreateCommand(); $cmd.CommandText = $Sql; $cmd.CommandTimeout = 600
        [void]$cmd.ExecuteNonQuery()
    } finally { $conn.Dispose() }
}

function Get-Result([string]$ConnStr, [string]$Sql) {
    $conn = New-Object System.Data.SqlClient.SqlConnection($ConnStr)
    try {
        $conn.Open()
        $adapter = New-Object System.Data.SqlClient.SqlDataAdapter($Sql, $conn)
        $table = New-Object System.Data.DataTable
        [void]$adapter.Fill($table)
        return ,$table
    } finally { $conn.Dispose() }
}

function Promote-Database([string]$DevName, [string]$UatName) {
    Write-Host "`n--- Promoting $DevName -> $UatName ---" -ForegroundColor Cyan

    # 0. The dev database must exist
    $devExists = Get-Scalar $masterConn "SELECT DB_ID('$DevName');"
    if (-not $devExists) {
        throw "Dev database '$DevName' not found on $Server. Run the sql setup scripts first (see sql\BUILD-STEP-BY-STEP.md)."
    }

    # 1. Backup (with INIT so the file is always a full, valid backup)
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $bak = Join-Path $BackupDir "${DevName}_$stamp.bak"
    Write-Host "  [1/3] BACKUP DATABASE [$DevName] -> $bak"
    Invoke-Batch $masterConn "BACKUP DATABASE [$DevName] TO DISK = N'$bak' WITH INIT, CHECKSUM;"

    # Retention: keep only the 5 newest backups per database
    Get-ChildItem $BackupDir -Filter "${DevName}_*.bak" |
        Sort-Object LastWriteTime -Descending | Select-Object -Skip 5 |
        Remove-Item -Force -ErrorAction SilentlyContinue

    # 2. Drop the old UAT database if it exists
    $uatExists = Get-Scalar $masterConn "SELECT DB_ID('$UatName');"
    if ($uatExists) {
        Write-Host "  [2/3] Dropping existing [$UatName]"
        Invoke-Batch $masterConn "ALTER DATABASE [$UatName] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$UatName];"
    } else {
        Write-Host "  [2/3] No existing [$UatName] - first promotion"
    }

    # 3. Restore as the UAT database, moving files to instance default folders
    Write-Host "  [3/3] RESTORE as [$UatName]"
    $dataPath = Get-Scalar $masterConn "SELECT SERVERPROPERTY('InstanceDefaultDataPath');"
    $logPath  = Get-Scalar $masterConn "SELECT SERVERPROPERTY('InstanceDefaultLogPath');"
    $files = Get-Result $masterConn "RESTORE FILELISTONLY FROM DISK = N'$bak';"

    $moves = @()
    $dataIndex = 0
    foreach ($row in $files.Rows) {
        if ($row.Type -eq 'D') {
            $dataIndex++
            if ($dataIndex -eq 1) { $fname = "$UatName.mdf" } else { $fname = "$UatName_$dataIndex.ndf" }
            $target = Join-Path $dataPath $fname
        } elseif ($row.Type -eq 'L') {
            $target = Join-Path $logPath "$UatName.ldf"
        } else { continue }
        $moves += "MOVE N'$($row.LogicalName)' TO N'$target',"
    }
    Invoke-Batch $masterConn "RESTORE DATABASE [$UatName] FROM DISK = N'$bak' WITH $($moves -join ' ') STATS = 25;"
    Write-Host "  done." -ForegroundColor Green
}

Write-Host "=== TOKORETAIL PROMOTION: DEV -> UAT ===" -ForegroundColor Cyan
Write-Host "Server: $Server"
Write-Host "Dev:    $DevOltp + $DevWh"
Write-Host "UAT:    $UatOltp + $UatWh"
Write-Host "Backups: $BackupDir (5 newest kept per database)"

Promote-Database $DevOltp $UatOltp
Promote-Database $DevWh   $UatWh

# ---------------- Verification of the UAT copy ----------------
Write-Host "`n=== UAT VERIFICATION ===" -ForegroundColor Cyan
$uatWhConn = "Server=$Server;Database=$UatWh;Trusted_Connection=True;TrustServerCertificate=True;Connect Timeout=60;"
$devWhConn = "Server=$Server;Database=$DevWh;Trusted_Connection=True;TrustServerCertificate=True;Connect Timeout=60;"

$kpiSql = @"
SELECT COUNT(DISTINCT order_id)       AS Orders,
       ISNULL(SUM(line_revenue), 0)   AS Revenue,
       ISNULL(SUM(qty), 0)            AS Units
FROM mart.fact_sales;
"@
$uatKpi = (Get-Result $uatWhConn $kpiSql).Rows[0]
$devKpi = (Get-Result $devWhConn $kpiSql).Rows[0]

$reconSql = @"
SELECT
  (SELECT SUM(oi.qty * p.unit_price)
     FROM [$UatOltp].dbo.order_items oi
     JOIN [$UatOltp].dbo.orders   o ON o.order_id   = oi.order_id
     JOIN [$UatOltp].dbo.products p ON p.product_id = oi.product_id) AS SourceRevenue,
  (SELECT ISNULL(SUM(line_revenue), 0) FROM mart.fact_sales)        AS MartRevenue;
"@
$recon = (Get-Result $uatWhConn $reconSql).Rows[0]

$orphanSql = @"
SELECT COUNT(*)
FROM mart.fact_sales f
LEFT JOIN mart.dim_date     d ON d.date_key     = f.date_key
LEFT JOIN mart.dim_customer c ON c.customer_key = f.customer_key
LEFT JOIN mart.dim_product  p ON p.product_key  = f.product_key
WHERE d.date_key IS NULL OR c.customer_key IS NULL OR p.product_key IS NULL;
"@
$orphans = Get-Scalar $uatWhConn $orphanSql

$check1 = [bool]($recon.SourceRevenue -eq $recon.MartRevenue)
$check2 = [bool]($orphans -eq 0)
$check3 = [bool]($uatKpi.Orders -eq $devKpi.Orders -and $uatKpi.Revenue -eq $devKpi.Revenue -and $uatKpi.Units -eq $devKpi.Units)

Write-Host ("  UAT KPIs: Orders={0}  Revenue={1}  Units={2}" -f $uatKpi.Orders, $uatKpi.Revenue, $uatKpi.Units)
$checks = @(
    [pscustomobject]@{ Check = "Source revenue = mart revenue (UAT)"; Result = $(if ($check1) { "PASS" } else { "FAIL" }) },
    [pscustomobject]@{ Check = "Orphan keys = 0";                      Result = $(if ($check2) { "PASS" } else { "FAIL" }) },
    [pscustomobject]@{ Check = "UAT KPIs equal dev KPIs (copy ok)";    Result = $(if ($check3) { "PASS" } else { "FAIL" }) }
)
$checks | Format-Table -AutoSize

$allPass = $check1 -and $check2 -and $check3

# ---------------- Promotion log ----------------
$logLine = "{0} | {1}->{2}, {3}->{4} | Orders={5} Revenue={6} Units={7} | {8}" -f `
    (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $DevOltp, $UatOltp, $DevWh, $UatWh,
    $uatKpi.Orders, $uatKpi.Revenue, $uatKpi.Units, $(if ($allPass) { "PASS" } else { "FAIL" })
Add-Content -Path (Join-Path $BackupDir "promotions.log") -Value $logLine

if ($allPass) {
    Write-Host "Promotion complete. UAT is ready for acceptance testing." -ForegroundColor Green
    Write-Host "Start the app against UAT with:  `$env:ASPNETCORE_ENVIRONMENT='UAT'  (see docs\ENVIRONMENTS.md)" -ForegroundColor Cyan
} else {
    Write-Host "Promotion finished but VERIFICATION FAILED - do not use UAT until fixed." -ForegroundColor Red
    exit 1
}
