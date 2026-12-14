<#
.SYNOPSIS
    Runs a .sql script file against SQL Server using System.Data.SqlClient.
    No sqlcmd required - splits the file on GO batch separators and executes
    each batch, exactly like SSMS would.

.EXAMPLE
    .\invoke-sqlfile.ps1 -File ..\sql\01-oltp-setup.sql
    .\invoke-sqlfile.ps1 -Server ".\SQLEXPRESS" -File ..\sql\04-verify.sql
#>
param(
    [Parameter(Mandatory = $true)][string]$File,
    [string]$Server = "localhost\SQLEXPRESS",
    # Optional SQL authentication (default empty = Windows auth, as always).
    # CI uses these: the SQL Server container only accepts a SQL login.
    [string]$SqlUser = "",
    [string]$SqlPassword = "",
    # -AsTable: emit result DataTables to the pipeline instead of printing
    # them (used by test-all.ps1 to parse PASS/FAIL rows programmatically)
    [switch]$AsTable
)

$ErrorActionPreference = "Stop"
$path = if ([System.IO.Path]::IsPathRooted($File)) { $File } else { Join-Path $PSScriptRoot $File }
$sqlText = Get-Content -Raw -Encoding UTF8 $path
if ($SqlUser) {
    $connStr = "Server=$Server;Database=master;User ID=$SqlUser;Password=$SqlPassword;TrustServerCertificate=True;"
} else {
    $connStr = "Server=$Server;Database=master;Trusted_Connection=True;TrustServerCertificate=True;"
}

# Split into batches on lines that are exactly GO (SSMS semantics)
$batches = [regex]::Split($sqlText, '(?im)^\s*GO\s*$') | Where-Object { $_.Trim() }

$conn = New-Object System.Data.SqlClient.SqlConnection($connStr)
try {
    $conn.Open()
    $i = 0
    foreach ($batch in $batches) {
        $i++
        $cmd = $conn.CreateCommand()
        $cmd.CommandText = $batch
        $cmd.CommandTimeout = 300
        try {
            $ds = New-Object System.Data.DataSet
            $adapter = New-Object System.Data.SqlClient.SqlDataAdapter($cmd)
            [void]$adapter.Fill($ds)
            foreach ($table in $ds.Tables) {
                if ($table.Rows.Count -gt 0 -or $table.Columns.Count -gt 0) {
                    # NOTE: the comma (,$table) stops PowerShell from
                    # unrolling the DataTable into its DataRows as it passes
                    # through the pipeline - callers get whole tables back.
                    if ($AsTable) { ,$table }
                    else { $table | Format-Table -AutoSize | Out-String -Width 200 | Write-Host }
                }
            }
        } catch {
            Write-Host "FAILED in batch $i of $([System.IO.Path]::GetFileName($path)):" -ForegroundColor Red
            Write-Host $_.Exception.Message
            Write-Host "---- batch text ----"
            Write-Host $batch
            Write-Host "--------------------"
            throw
        }
    }
    Write-Host "OK: $([System.IO.Path]::GetFileName($path)) - $i batch(es) executed." -ForegroundColor Green
} finally { $conn.Dispose() }