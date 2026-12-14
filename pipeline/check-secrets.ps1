<#
.SYNOPSIS
    Secret scanner - the CI gate that keeps secrets out of git.

.DESCRIPTION
    Scans every tracked file (git ls-files; falls back to a directory walk
    outside a repo) for secret-looking patterns: connection-string passwords,
    storage account keys / SAS tokens, GitHub / AWS / OpenAI key formats,
    private key blocks.

    Known PLACEHOLDER values are whitelisted - they are documented stand-ins,
    not real credentials:
      * REPLACE_ME            - ADF linked-service artifacts
      * ChangeMe!2026#Local   - 07-security.sql local placeholder login
      * Ci_0nly_P@ssw0rd!     - throwaway password for the ephemeral CI
                                SQL container (.github/workflows/ci.yml)
      * <...> / $variable     - documentation placeholders and code that
                                builds connection strings at runtime

    Exit code: 0 = clean, 1 = findings (do not push / do not merge).

.EXAMPLE
    .\check-secrets.ps1
    .\check-secrets.ps1 -Root C:\path\to\repo
#>
[CmdletBinding()]
param(
    [string]$Root = ""
)

$ErrorActionPreference = "Stop"
if (-not $Root) { $Root = Split-Path $PSScriptRoot -Parent }

# --- Placeholder values that are allowed (documented, not real secrets) ----
$allowedExact = @(
    'REPLACE_ME',
    'ChangeMe!2026#Local',
    'Ci_0nly_P@ssw0rd!'
)

# --- Patterns worth flagging -------------------------------------------------
$patterns = @(
    @{ Name = 'connection-string password';
       Regex = '(?i)\b(password|pwd)\s*=\s*''?([^''"\s;]{4,})''?' },
    @{ Name = 'storage account key';
       Regex = '(?i)AccountKey=([A-Za-z0-9+/=]{40,})' },
    @{ Name = 'SAS token';
       Regex = '(?i)(SharedAccessSignature|SharedAccessKey|sas)=[A-Za-z0-9%+/=]{20,}' },
    @{ Name = 'GitHub token';
       Regex = '\b(ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{50,})\b' },
    @{ Name = 'AWS access key id';
       Regex = '\b(AKIA[0-9A-Z]{16})\b' },
    @{ Name = 'OpenAI-style key';
       Regex = '\bsk-[A-Za-z0-9]{32,}\b' },
    @{ Name = 'private key block';
       Regex = '-----BEGIN [A-Z ]*PRIVATE KEY-----' }
)

# --- Collect the files to scan ----------------------------------------------
$files = @()
$gitOk = $false
try {
    $null = & git -C $Root rev-parse --is-inside-work-tree 2>$null
    if ($LASTEXITCODE -eq 0) {
        $gitOk = $true
        $files = @(& git -C $Root ls-files)
    }
} catch { }

if (-not $gitOk) {
    $files = @(Get-ChildItem $Root -Recurse -File |
        Where-Object { $_.FullName -notmatch '\\(\.git|bin|obj|backups|node_modules)\\' } |
        ForEach-Object { $_.FullName.Substring($Root.Length + 1) })
} else {
    # Tracked files PLUS untracked-but-not-ignored files: exactly the set
    # that could end up in a commit (what CI checks out, what you are about
    # to add). Gitignored files (backups\, bin\, obj\) are skipped.
    $files = @(& git -C $Root ls-files --cached --others --exclude-standard)
}

# Skip binaries and large artifacts - secrets hide in text.
$skipExt = @('.bak', '.pbix', '.png', '.jpg', '.jpeg', '.gif', '.ico',
             '.dll', '.exe', '.nupkg', '.snupkg', '.pdb', '.pdf', '.zip',
             '.mdf', '.ldf', '.ndf', '.tsr')

# --- Scan --------------------------------------------------------------------
$findings = @()
$allowed  = @()

foreach ($rel in $files) {
    $full = Join-Path $Root $rel
    $ext  = [System.IO.Path]::GetExtension($rel).ToLowerInvariant()
    if ($skipExt -contains $ext) { continue }
    if (-not (Test-Path -LiteralPath $full)) { continue }

    $lineNo = 0
    foreach ($line in @(Get-Content -LiteralPath $full -ErrorAction SilentlyContinue)) {
        $lineNo++
        foreach ($p in $patterns) {
            foreach ($m in [regex]::Matches($line, $p.Regex)) {
                # The password pattern captures the value in group 2 (or 1
                # for the others); decide whether it is a real finding.
                $value = if ($m.Groups.Count -gt 2) { $m.Groups[2].Value } else { $m.Groups[1].Value }

                # Markdown/docs often glue punctuation onto placeholders
                # (Password=<your-password>`) - trim it before judging.
                $trimmed = $value.TrimEnd(')', '`', ']', '*', '.', ',', ':')

                $isAllowed =
                    ($trimmed -eq '') -or               # pure punctuation = placeholder
                    ($allowedExact -contains $trimmed) -or
                    ($trimmed -match '^<.*>$') -or      # <your-password> docs
                    ($trimmed -match '^\$') -or         # $env:VAR / $SqlPassword
                    ($trimmed -match '^@\{') -or        # ADF @{expression}
                    ($trimmed -match '^[.\*xX]{2,}$')   # ... / *** / xxx doc placeholders
                if ($isAllowed) {
                    $allowed += [pscustomobject]@{ File = $rel; Line = $lineNo; Pattern = $p.Name }
                    continue
                }

                $masked = $value.Substring(0, [Math]::Min(4, $value.Length)) + '***'
                $findings += [pscustomobject]@{
                    File = $rel; Line = $lineNo; Pattern = $p.Name; Masked = $masked
                }
            }
        }
    }
}

# --- Report -------------------------------------------------------------------
Write-Host "=== TOKORETAIL SECRET SCAN ==="
Write-Host "Root: $Root  ($(if ($gitOk) { 'git-tracked files' } else { 'directory walk' }))"
Write-Host "Files scanned: $($files.Count)  |  whitelisted placeholders skipped: $($allowed.Count)"
Write-Host ""

if ($findings.Count -eq 0) {
    Write-Host "SECRET SCAN: CLEAN - no secrets found." -ForegroundColor Green
    exit 0
} else {
    Write-Host "SECRET SCAN: $($findings.Count) FINDING(S) - remove these before pushing:" -ForegroundColor Red
    $findings | ForEach-Object {
        Write-Host ("  {0}:{1}  [{2}]  value starts: {3}" -f $_.File, $_.Line, $_.Pattern, $_.Masked) -ForegroundColor Red
    }
    exit 1
}