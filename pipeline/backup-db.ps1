<#
.SYNOPSIS
    Safety backup of one database into the project's backups folder.

.DESCRIPTION
    BACKUP DATABASE ... WITH INIT, CHECKSUM - a full, verified backup file.
    Keeps the 5 newest backups per database (retention policy, same rule as
    promote-to-uat.ps1). Use this before risky changes (schema edits, data
    experiments); restore with restore-db.ps1.

    Files land in ..\backups (gitignored - backups never go into git).

.EXAMPLE
    .\backup-db.ps1 -Database TokoRetail
    .\backup-db.ps1 -Database TokoRetailDW
#>
param(
    [Parameter(Mandatory = $true)][string]$Database,
    [string]$Server      = "localhost\SQLEXPRESS",
    [string]$Destination = ""
)

$ErrorActionPreference = "Stop"

# Same database-name rule the pipeline uses: letters, digits, underscore only.
if ($Database -notmatch '^[A-Za-z0-9_]+$') {
    throw "Invalid database name '$Database' (letters, digits, underscore only)."
}

if (-not $Destination) {
    $Destination = Join-Path (Split-Path $PSScriptRoot -Parent) "backups"
}
if (-not (Test-Path $Destination)) {
    New-Item -ItemType Directory -Path $Destination | Out-Null
}

$masterConn = "Server=$Server;Database=master;Trusted_Connection=True;TrustServerCertificate=True;Connect Timeout=60;"

# The database must exist before we can back it up.
$conn = New-Object System.Data.SqlClient.SqlConnection($masterConn)
try {
    $conn.Open()
    $cmd = $conn.CreateCommand(); $cmd.CommandText = "SELECT DB_ID('$Database');"
    $id = $cmd.ExecuteScalar()
    if ($id -is [System.DBNull] -or $null -eq $id) {
        throw "Database '$Database' not found on $Server. Nothing to back up."
    }
} finally { $conn.Dispose() }

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$bak   = Join-Path $Destination "${Database}_$stamp.bak"

Write-Host "=== TOKORETAIL SAFETY BACKUP ==="
Write-Host "Server: $Server"
Write-Host "Database: $Database"
Write-Host "Target:   $bak"

$conn = New-Object System.Data.SqlClient.SqlConnection($masterConn)
try {
    $conn.Open()
    $cmd = $conn.CreateCommand()
    $cmd.CommandTimeout = 600
    $cmd.CommandText = "BACKUP DATABASE [$Database] TO DISK = N'$bak' WITH INIT, CHECKSUM;"
    [void]$cmd.ExecuteNonQuery()
} finally { $conn.Dispose() }

# Retention: keep only the 5 newest backups for THIS database.
$kept = @(Get-ChildItem $Destination -Filter "${Database}_*.bak" |
    Sort-Object LastWriteTime -Descending)
$kept | Select-Object -Skip 5 | Remove-Item -Force -ErrorAction SilentlyContinue
$keptCount = @($kept | Select-Object -First 5).Count

Write-Host ""
Write-Host "Backup complete (CHECKSUM verified)." -ForegroundColor Green
Write-Host "Backups kept for ${Database}: $keptCount (max 5)"
Write-Host "Restore with:  .\restore-db.ps1 -Database $Database"