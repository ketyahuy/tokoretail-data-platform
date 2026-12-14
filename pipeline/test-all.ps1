<#
.SYNOPSIS
    TokoRetail quality gate - the data equivalent of a CI test suite.
    Runs sql\09-quality-tests.sql (11 automated checks) and exits 0 only
    when EVERY check passes. Also prints sql\04-verify.sql for humans and
    does an optional (soft) app health check.

.DESCRIPTION
    Order of operations in a real platform:
      1. the pipeline runs        (run-pipeline.ps1 or POST /api/pipeline/run)
      2. THIS script gates it     (quality tests, exit code 0 = PASS / 1 = FAIL)
      3. promote to UAT           (promote-to-uat.ps1)
    A non-zero exit code means: do not promote, do not trust the mart.

    Works for DEV and UAT: -WhDb / -OltpDb retarget both SQL scripts by
    substituting the warehouse and source database names into temporary
    copies - the checked-in scripts stay DEV-default and untouched.

.EXAMPLE
    .\run-pipeline.ps1 ; .\test-all.ps1                        # dev gate
    .\test-all.ps1 -WhDb TokoRetailDW_UAT -OltpDb TokoRetail_UAT   # UAT gate
    .\test-all.ps1 -SkipAppCheck                               # no dashboard running
#>
param(
    [string]$Server = "localhost\SQLEXPRESS",
    [string]$WhDb   = "TokoRetailDW",
    [string]$OltpDb = "TokoRetail",
    [string]$AppUrl = "http://localhost:5002",
    # Optional SQL authentication (default empty = Windows auth, as always).
    # CI uses these: the SQL Server container only accepts a SQL login.
    [string]$SqlUser = "",
    [string]$SqlPassword = "",
    [switch]$SkipAppCheck
)

$ErrorActionPreference = "Stop"
$envName = if ($WhDb -like "*_UAT") { "UAT" } else { "DEV" }

# Auth splat: empty by default (Windows auth); CI passes -SqlUser/-SqlPassword.
$authArgs = @{}
if ($SqlUser) { $authArgs.SqlUser = $SqlUser; $authArgs.SqlPassword = $SqlPassword }

# Make a temp copy of a SQL file with database names substituted, so the
# same script can gate DEV or UAT without editing the checked-in file.
function New-AdaptedCopy([string]$SqlFile, [hashtable]$Replacements) {
    $text = Get-Content -Raw -Encoding UTF8 $SqlFile
    foreach ($key in $Replacements.Keys) { $text = $text.Replace($key, $Replacements[$key]) }
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) `
                     ("tokoretail-" + [Guid]::NewGuid().ToString("N") + ".sql")
    Set-Content -Path $tmp -Value $text -Encoding UTF8
    return $tmp
}

Write-Host "=== TOKORETAIL QUALITY GATE ($envName) ===" -ForegroundColor Cyan
Write-Host "Warehouse: $WhDb  |  Source: $OltpDb  |  Server: $Server`n"

$invoke = Join-Path $PSScriptRoot "invoke-sqlfile.ps1"
# Cross-platform path to the sql folder: Join-Path + a plain "sql" segment
# works on Windows AND Linux (CI runs this same gate in a container).
$sqlDir = Join-Path (Split-Path $PSScriptRoot -Parent) "sql"
$gate = 0   # 0 = PASS, 1 = FAIL

# ---- Step 1: the quality tests (09) - THIS is the gate ----
Write-Host "--- 09-quality-tests.sql (the gate) ---"
$qualitySql = Join-Path $sqlDir "09-quality-tests.sql"
$qualityCopy = New-AdaptedCopy $qualitySql @{
    "USE [TokoRetailDW];" = "USE [$WhDb];"
    "= N'TokoRetail';"    = "= N'$OltpDb';"
}
try {
    $tables = @(& $invoke -File $qualityCopy -Server $Server @authArgs -AsTable)

    $report = $null; $verdict = $null
    foreach ($t in $tables) {
        $names = @($t.Columns | ForEach-Object { $_.ColumnName })
        if ($names -contains "TestNo")      { $report  = $t }
        if ($names -contains "QualityGate") { $verdict = $t }
    }

    if ($report) {
        $report | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
    }
    if (-not $verdict) {
        throw "No verdict row returned - did 09-quality-tests.sql change?"
    }

    $v = $verdict.Rows[0]
    if ($v["QualityGate"] -eq "PASS") {
        Write-Host "QUALITY GATE: PASS ($($v["Passed"])/$($v["TotalTests"]) checks)" -ForegroundColor Green
    } else {
        Write-Host "QUALITY GATE: FAIL ($($v["Passed"])/$($v["TotalTests"]) checks passed)" -ForegroundColor Red
        $gate = 1
    }
} catch {
    Write-Host "QUALITY GATE: ERROR - $($_.Exception.Message)" -ForegroundColor Red
    $gate = 1
} finally {
    Remove-Item $qualityCopy -ErrorAction SilentlyContinue
}

# ---- Step 2: 04-verify.sql - informational, for humans ----
Write-Host "`n--- 04-verify.sql (informational) ---"
$verifySql = Join-Path $sqlDir "04-verify.sql"
$verifyCopy = New-AdaptedCopy $verifySql @{
    "USE TokoRetailDW;" = "USE $WhDb;"
    "TokoRetail.dbo."   = "$OltpDb.dbo."
}
try {
    & $invoke -File $verifyCopy -Server $Server @authArgs
} catch {
    Write-Host "04-verify.sql failed: $($_.Exception.Message)" -ForegroundColor Yellow
} finally {
    Remove-Item $verifyCopy -ErrorAction SilentlyContinue
}

# ---- Step 3: app health (SOFT - the dashboard may simply be off) ----
if (-not $SkipAppCheck) {
    Write-Host "`n--- App health ($AppUrl/api/health) ---"
    try {
        $h = Invoke-RestMethod -Uri "$AppUrl/api/health" -TimeoutSec 5
        if ($h.lastRun) {
            Write-Host ("App ok - env $($h.environment), oltp $($h.oltpDatabase); " +
                        "last run #$($h.lastRun.runId) $($h.lastRun.status) at $($h.lastRun.startedAt)")
        } else {
            Write-Host "App ok - env $($h.environment), oltp $($h.oltpDatabase); no pipeline run recorded yet"
        }
    } catch {
        Write-Host "App not reachable (dashboard off?) - NOT a gate failure." -ForegroundColor Yellow
    }
}

Write-Host ""
if ($gate -eq 0) {
    Write-Host "=== QUALITY GATE: PASS - safe to promote / publish ===" -ForegroundColor Green
} else {
    Write-Host "=== QUALITY GATE: FAIL - do NOT promote; fix the data first ===" -ForegroundColor Red
}
exit $gate