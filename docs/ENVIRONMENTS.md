# Environments: DEV and UAT

How this project separates "building" from "acceptance testing" — the same
discipline real teams use with dev / test / staging / prod servers.

## The two environments

| | DEV | UAT |
|---|---|---|
| Databases | `TokoRetail` + `TokoRetailDW` | `TokoRetail_UAT` + `TokoRetailDW_UAT` |
| Purpose | Build & test changes | Acceptance-test a frozen copy |
| Who changes it | Developers (you) | **Nobody** — only promotion replaces it |
| App mode | default (`dotnet run`) | `ASPNETCORE_ENVIRONMENT=UAT` |
| Rebuilt by | `sql\` setup scripts + pipeline | `pipeline\promote-to-uat.ps1` |

> Real companies run each environment on its own server. On one local Express
> instance the equivalent is separate databases + separate app configs —
> same principle: **UAT is a frozen copy nobody develops in.**

## Promotion flow

dev changes → tested in dev → **promote** → acceptance-test in UAT → (prod later)

```powershell
cd pipeline
.\promote-to-uat.ps1
```

What the script does (the real promotion pattern):

1. **BACKUP** each dev database to `backups\*.bak` (keeps the 5 newest per
   database — a retention policy; the folder is git-ignored).
2. **RESTORE** each backup as the UAT database (`WITH MOVE` to the instance's
   default data/log folders — file names resolved automatically).
3. **VERIFY** the UAT copy: source-vs-mart revenue reconciliation, orphan
   keys = 0, UAT KPIs equal dev KPIs. Prints PASS/FAIL and appends a line to
   `backups\promotions.log`.

If verification fails, the script exits with code 1 — **do not use UAT**.

### One-time setup (already done on this machine)

SQL Server's service account must be able to write the backup files:

```powershell
icacls "C:\Users\ketya\tokoretail-project\backups" /grant "NT Service\MSSQL`$SQLEXPRESS:(OI)(CI)M"
```

(Without this, BACKUP fails with *Operating system error 5 — Access is denied*.)

## Running the app per environment

Config layers, lowest priority first (later wins):

1. `appsettings.json` — dev defaults (`TokoRetailDW`, OLTP `TokoRetail`)
2. `appsettings.Uat.json` — UAT overrides (loaded only when the environment is `UAT`)
3. Environment variables — win over both (the production pattern:
   `ConnectionStrings__TokoRetail`, `Pipeline__OltpDatabase`)

```powershell
cd app\TokoRetailApp

# DEV — default mode
dotnet run --no-launch-profile --urls http://localhost:5002

# UAT — acceptance mode
$env:ASPNETCORE_ENVIRONMENT = 'UAT'
dotnet run --no-launch-profile --urls http://localhost:5003
```

Confirm which environment you are in: `GET /api/health` returns
`environment` and `oltpDatabase`.

> Run the app with `dotnet run` from the project folder (not the exe in
> `bin\`) — the dashboard files (`wwwroot\`) are served from the project
> folder's content root.

## Verified acceptance test (2026-12-14)

- Both modes report the correct environment / OLTP database (`/api/health`)
- Both show the verified baseline: **60 / 67,948,000 / 453**
- UAT write test (Notebook 15,000 → 500,000 + pipeline run): UAT revenue →
  88,318,000 while **DEV stayed 67,948,000** — environments are isolated
- Revert restores the UAT baseline

## Rules

1. Never develop directly in UAT. Fix in dev, re-promote.
2. Promote only after dev tests pass (`04-verify.sql` / pipeline output).
3. Every promotion is logged (`backups\promotions.log`) and verified.
4. UAT databases are disposable — they can always be rebuilt by promoting again.