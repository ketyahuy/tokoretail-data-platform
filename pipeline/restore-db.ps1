<#
.SYNOPSIS
    Restores a database from a .bak file (default: the newest backup in
    ..\backups). Overwrites the target database - it is a safety net, not
    a second copy.

.DESCRIPTION
    RESTORE DATABASE ... WITH REPLACE, moving the files to the SQL Server
    instance default data/log folders (same technique as promote-to-uat.ps1).

    Asks for confirmation before overwriting; pass -Force to skip the prompt
    (scripts / automation only).

    After restoring, prints what came back: backup date + (for warehouse
    databases) the mart KPIs, so you can see exactly which point in time
    you restored.

.EXAMPLE
    .\restore-db.ps1 -Database TokoRetail                 # newest backup, asks first
    .\restore-db.ps1 -Database TokoRetail -Force          # no prompt
    .\restore-db.ps1 -Database TokoRetailDW -BackupFile ..\backups\TokoRetailDW_20261214-103821.bak
#>
param(
    [Parameter(Mandatory = $true)][string]$Database,
    [string]$BackupFile  = "",
    [string]$Server      = "localhost\SQLEXPRESS",
    [string]$Destination = "",
    [switch]$Force
)

$ErrorActionPreference = "Stop"

if ($Database -notmatch '^[A-Za-z0-9_]+$') {
    throw "Invalid database name '$Database' (letters, digits, underscore only)."
}
if (-not $Destination) {
    $Destination = Join-Path (Split-Path $PSScriptRoot -Parent) "backups"
}

# --- 1. Resolve the backup file -------------------------------------------
if (-not $BackupFile) {
    $latest = Get-ChildItem $Destination -Filter "${Database}_*.bak" -ErrorAction SilentlyContinue |
              Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $latest) {
        throw "No backup found for '$Database' in $Destination. Create one with backup-db.ps1."
    }
    $BackupFile = $latest.FullName
}
if (-not (Test-Path $BackupFile)) {
    throw "Backup file not found: $BackupFile"
}

$masterConn = "Server=$Server;Database=master;Trusted_Connection=True;TrustServerCertificate=True;Connect Timeout=60;"

function Get-Scalar([string]$ConnStr, [string]$Sql) {
    $conn = New-Object System.Data.SqlClient.SqlConnection($ConnStr)
    try {
        $conn.Open()
        $cmd = $conn.CreateCommand(); $cmd.CommandText = $Sql; $cmd.CommandTimeout = 600
        $result = $cmd.ExecuteScalar()
        if ($result -is [System.DBNull]) { return $null }
        return $result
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

# --- 2. Show what we are about to do, then confirm -------------------------
$hdr = (Get-Result $masterConn "RESTORE HEADERONLY FROM DISK = N'$BackupFile';").Rows[0]

Write-Host "=== TOKORETAIL RESTORE ==="
Write-Host "Target database: $Database (on $Server)"
Write-Host "Backup file:     $BackupFile"
$when = "{0:yyyy-MM-dd HH:mm:ss}" -f $hdr.BackupFinishDate
if ($hdr.ComputerName) { $when += "  (machine: $($hdr.ComputerName))" }
Write-Host "Backup taken:    $when"
Write-Host ""
Write-Host "WARNING: this OVERWRITES [$Database] with the backup above." -ForegroundColor Yellow

if (-not $Force) {
    $answer = Read-Host "Type YES to continue (anything else cancels)"
    if ($answer -cne "YES") {
        Write-Host "Cancelled. Nothing was changed."
        exit 0
    }
}

# --- 3. Restore (WITH REPLACE, files moved to instance default folders) ----
$dataPath = Get-Scalar $masterConn "SELECT SERVERPROPERTY('InstanceDefaultDataPath');"
$logPath  = Get-Scalar $masterConn "SELECT SERVERPROPERTY('InstanceDefaultLogPath');"
$files    = Get-Result $masterConn "RESTORE FILELISTONLY FROM DISK = N'$BackupFile';"

$moves = @()
$dataIndex = 0
foreach ($row in $files.Rows) {
    if ($row.Type -eq 'D') {
        $dataIndex++
        if ($dataIndex -eq 1) { $fname = "$Database.mdf" } else { $fname = "${Database}_$dataIndex.ndf" }
        $target = Join-Path $dataPath $fname
    } elseif ($row.Type -eq 'L') {
        $target = Join-Path $logPath "$Database.ldf"
    } else { continue }
    $moves += "MOVE N'$($row.LogicalName)' TO N'$target',"
}

$exists = Get-Scalar $masterConn "SELECT DB_ID('$Database');"
if ($exists) {
    # Kick existing connections out first so the restore cannot be blocked.
    [void](Get-Scalar $masterConn "ALTER DATABASE [$Database] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;")
}

$conn = New-Object System.Data.SqlClient.SqlConnection($masterConn)
try {
    $conn.Open()
    $cmd = $conn.CreateCommand()
    $cmd.CommandTimeout = 600
    $cmd.CommandText = "RESTORE DATABASE [$Database] FROM DISK = N'$BackupFile' WITH REPLACE, $($moves -join ' ') STATS = 25;"
    [void]$cmd.ExecuteNonQuery()
} finally { $conn.Dispose() }

Write-Host ""
Write-Host "Restore complete. [$Database] now contains the state from the backup above." -ForegroundColor Green

# --- 4. Show what came back -------------------------------------------------
$dbConn = "Server=$Server;Database=$Database;Trusted_Connection=True;TrustServerCertificate=True;Connect Timeout=60;"
$hasMart = Get-Scalar $dbConn "SELECT OBJECT_ID('mart.fact_sales');"
if ($hasMart) {
    $kpi = (Get-Result $dbConn @"
SELECT COUNT(DISTINCT order_id)     AS Orders,
       ISNULL(SUM(line_revenue), 0) AS Revenue,
       ISNULL(SUM(qty), 0)          AS Units
FROM mart.fact_sales;
"@).Rows[0]
    Write-Host ("Restored KPIs: Orders={0}  Revenue={1}  Units={2}" -f $kpi.Orders, $kpi.Revenue, $kpi.Units)
}
Write-Host "Sanity-check, then re-run the pipeline if the source data changed."