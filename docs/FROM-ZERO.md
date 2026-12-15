# 🚀 From Zero to Full Platform — complete setup, tools, integration & usage

> **The operational manual.** Everything needed to rebuild this entire platform
> on a fresh Windows machine **from nothing**: exact tools and versions,
> installation commands, the zero-to-running startup sequence with expected
> results, how every component is wired together, and the full usage reference.
>
> Versions below were verified on the build machine on **2026-12-15**.
> Companion docs: `README.md` (index) · `PROJECT-REPORT.md` (the deep story) ·
> `RUNBOOK.md` (daily operations) · each folder's `BUILD-STEP-BY-STEP.md`
> (click-by-click rebuild guides).

---

## 1. What you are building (30 seconds)

A complete data engineering platform for a fictional retailer, **TokoRetail**:

```
┌─────────────┐  extract + land   ┌──────────────────────────────┐
│  TokoRetail │ ────────────────► │  TokoRetailDW                │
│  (OLTP)     │  cross-db INSERT  │  raw ─► stg ─► mart          │
│  4 tables   │                   │  (mart.sp_RefreshMart, T-SQL)│
└─────────────┘                   └──────┬───────────────┬───────┘
     local: run-pipeline.ps1             │               │
     cloud: ADF pl_elt (scheduled) ──────┘               │
                                    3 read queries       │ 4 mart tables
                                 ┌──────────────────────▼───────────────┐
                                 │   .NET 8 API + Dapper                │
                                 │   + HTML/JS dashboard (:5002)        │
                                 └───────────────────┬──────────────────┘
                              ┌──────────────────────▼──────────────────┐
                              │   Power BI Desktop (same star schema)   │
                              └─────────────────────────────────────────┘
```

**The baseline every consumer must agree on:** **60 orders · US$ 67,948,000
revenue · 453 units** (150 fact rows, one per order line; 12 customers;
15 products; 11 months of history).

**The platform's three rules** (they explain every design choice):

1. **ELT** — land raw first, transform in version-controlled SQL.
2. **Quality gate** — 11 automated checks; exit 0 = PASS. No green gate, no promotion.
3. **Writes only through stored procedures** — the app never runs raw SQL against the source.

---

## 2. Tools & versions — the exact inventory

### 2.1 What is installed (verified versions)

| # | Tool | Version on this machine | Needed for | Required? |
|---|------|------------------------|-----------|-----------|
| 1 | **Windows PowerShell** | 5.1.22621.6133 | All pipeline scripts (built into Windows — nothing to install) | ✅ Yes |
| 2 | **SQL Server 2022 Express** | 16.0.1000.6 RTM (Express Edition, 64-bit) | The databases (OLTP + warehouse) | ✅ Yes |
| 3 | **.NET SDK 8** (LTS) | 8.0.428 | The API + dashboard app | ✅ Yes |
| 4 | **Git** | 2.56.1.windows.2 | Version control + CI | ✅ Yes |
| 5 | **GitHub CLI** | 2.106.1 | Repo + watching CI from the terminal | Recommended |
| 6 | **go-sqlcmd** | 1.10.0 | Handy SQL command line (the platform itself does **not** need it — `invoke-sqlfile.ps1` uses .NET's built-in SqlClient) | Optional |
| 7 | **Power BI Desktop** | 2.160 | The BI report (`powerbi\tokoretail-sales.pbix`) | Optional |
| 8 | **Azure CLI** | 2.94.1 | The cloud deploy (`azure\`) only | Optional |
| 9 | **SSMS / Azure Data Studio** | any recent | GUI alternative for running `.sql` files | Optional |

### 2.2 Installing everything from zero (one command per tool)

Open PowerShell **as a normal user** (winget works without admin for these):

```powershell
# --- required ---
winget install Microsoft.SQLServer.2022.Express   # SQL Server 2022 Express
winget install Microsoft.DotNet.SDK.8             # .NET 8 SDK (LTS)
winget install Git.Git                            # Git

# --- recommended ---
winget install GitHub.cli                         # GitHub CLI

# --- optional ---
winget install Microsoft.Sqlcmd                   # go-sqlcmd (SQL command line)
winget install Microsoft.PowerBI                  # Power BI Desktop
winget install Microsoft.AzureCLI                 # Azure CLI (cloud only)
```

> **After installing, open a NEW terminal** so PATH updates apply.
> SQL Server Express installs with the default instance name **SQLEXPRESS**
> and **Windows authentication** — both are exactly what this platform expects.
> No configuration needed.

### 2.3 Verifying the installation

```powershell
# 1. SQL Server services running?
Get-Service 'MSSQL$SQLEXPRESS', SQLBrowser | Select-Object Name, Status, StartType
#    -> both Running; set SQLBrowser to Automatic once:
#    Set-Service SQLBrowser -StartupType Automatic   (admin PowerShell)

# 2. SQL Server answers? (go-sqlcmd needs the lpc: prefix for local instances)
sqlcmd -S "lpc:localhost\SQLEXPRESS" -E -Q "SELECT @@VERSION" -W
#    -> Microsoft SQL Server 2022 ... Express Edition

# 3. .NET SDK?
dotnet --version          # -> 8.0.x

# 4. Git + GitHub CLI?
git --version             # -> git version 2.x
gh --version              # -> gh version 2.x
```

### 2.4 Two Windows gotchas (both cost us time once)

| Gotcha | Symptom | Fix |
|---|---|---|
| **Execution policy** | `...\run-pipeline.ps1 cannot be loaded because running scripts is disabled` | One-time: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` — or run any script as `powershell -NoProfile -ExecutionPolicy Bypass -File .\script.ps1` |
| **`dotnet` not recognized** | Command not found even after install | Open a **new** terminal; or use the full path `"C:\Program Files\dotnet\dotnet.exe"` |

---

## 3. Zero to running — the full startup sequence

Every step shows the command, what it does, and how to know it worked.
Total time on a fresh machine: **~20 minutes** (most of it downloads).

### Step 1 — Get the code

```powershell
cd C:\Users\ketya                      # or any folder you like
git clone https://github.com/ketyahuy/tokoretail-data-platform.git
cd tokoretail-data-platform\pipeline
```

*(On the build machine the project lives at `C:\Users\ketya\tokoretail-project`.)*

### Step 2 — Create the source database (OLTP)

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\01-oltp-setup.sql
```

Creates database **`TokoRetail`** with 4 tables (`customers`, `products`,
`orders`, `order_items`) and seed data: **12 customers · 15 products ·
60 orders · 150 order items** across 11 months of 2026.
✅ *Worked if:* it finishes without errors.

### Step 3 — Create the data warehouse

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\02-warehouse-setup.sql
```

Creates database **`TokoRetailDW`** with three schemas — `raw` (faithful
landing copies), `stg` (typed/cleaned), `mart` (the star schema:
`dim_date`, `dim_customer`, `dim_product`, `fact_sales`).
✅ *Worked if:* no errors; the DW database now exists.

### Step 4 — Create the transform procedure

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\03-transform-proc.sql
```

Creates **`mart.sp_RefreshMart`** — the whole "T" of ELT: truncate-load that
rebuilds the star schema from `stg` in one transaction.
✅ *Worked if:* no errors.

### Step 5 — Create the write procedures (the app's only write path)

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\06-write-procs.sql
```

Creates **`dbo.sp_UpdateProductPrice`** and **`dbo.sp_AddOrder`** in the OLTP
database — validation lives in the database; the API is a thin door.
✅ *Worked if:* no errors. **Without this step the dashboard's write panel
will fail** (procedure not found).

### Step 6 — Create the audit table

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\08-ops-audit.sql
```

Creates **`ops.pipeline_runs`** + `ops.vw_last_run` in the warehouse — every
pipeline run records one row (RUNNING → SUCCESS/FAILED, counts, errors).
✅ *Worked if:* no errors. The pipeline still runs without it, but nothing is
recorded (it prints `Audit: SKIPPED`).

### Step 7 — Run the pipeline (the first ELT)

```powershell
.\run-pipeline.ps1
```

The full flow: **audit row → land** OLTP→`raw` (cross-database
`INSERT...SELECT`) **→ transform** (`EXEC mart.sp_RefreshMart`) **→ verify**
(reconciles mart against source).
✅ *Worked if:* it ends with verification counts matching the source
(**60 orders / 150 lines**) and an audit row with status **SUCCESS**.

### Step 8 — Pass the quality gate

```powershell
.\test-all.ps1
echo $LASTEXITCODE     # -> 0
```

Runs `sql\09-quality-tests.sql` — **11 automated checks** (row counts vs
source, revenue/units reconciliation, orphan keys, NULLs, duplicates, value
sanity, mart not empty) — plus `04-verify.sql` for humans and a soft app
health check.
✅ *Worked if:* **11/11 PASS** and exit code **0**. Exit 1 = do not promote.

### Step 9 — Start the app

```powershell
cd ..\app\TokoRetailApp
dotnet run --no-launch-profile --urls http://localhost:5002
```

✅ *Worked if:* the console prints **`Now listening on: http://localhost:5002`**.
(Keep this terminal open — closing it stops the app.)

### Step 10 — Verify the whole platform

Open **http://localhost:5002** in a browser.

| Check | Expected |
|---|---|
| KPI cards | **60** orders · **67,948,000** revenue · **453** units |
| Revenue by Month chart | 11 bars (no Feb 2026 — a deliberate gap) |
| Top 5 Products | **Desk** first: 12,600,000 · 28 units @ 450,000 |
| Pipeline Monitor panel | Recent run, **SUCCESS**, with row counts |
| API health | `Invoke-RestMethod http://localhost:5002/api/health` → status ok, environment DEV |

🎉 **That is the complete platform, running from zero.** Everything below is
usage, integrations, and the optional extras (write demo, Power BI, UAT, CI).

---

## 4. Integration map — how every piece is wired together

### 4.1 The wiring table (component → component → how → where it's configured)

| From | To | How | Where it's configured |
|---|---|---|---|
| Dashboard (`app\...\wwwroot\index.html`) | API on `:5002` | Browser `fetch()` of `/api/*` JSON endpoints | Relative URLs in the page's JS |
| API (`Program.cs`) | `TokoRetailDW` → **mart only** (reads) | Dapper + SQL, one connection string | `appsettings.json` → `ConnectionStrings:TokoRetail` |
| API | OLTP **writes** | **Only** `EXEC sp_UpdateProductPrice` / `sp_AddOrder` — never raw SQL | `sql\06-write-procs.sql` |
| API | The pipeline | `POST /api/pipeline/run` executes the same SQL as `run-pipeline.ps1` | `appsettings.json` → `Pipeline:OltpDatabase` |
| `run-pipeline.ps1` | Both databases | `System.Data.SqlClient` (built into PowerShell) — cross-db `INSERT...SELECT` + `EXEC mart.sp_RefreshMart` | `-Server` / `-OltpDb` / `-WhDb` params (defaults = DEV) |
| Pipeline | `ops.pipeline_runs` | One audit row per run, written before and closed after | `sql\08-ops-audit.sql` |
| `test-all.ps1` | `09-quality-tests.sql` + `04-verify.sql` + app health | Runs them, parses PASS/FAIL, **exit 0 = PASS** | `-WhDb` / `-OltpDb` / `-AppUrl` params |
| `promote-to-uat.ps1` | DEV → UAT databases | Backup (CHECKSUM) → restore as `_UAT` → verify → append `backups\promotions.log` | `-DevOltp/-DevWh/-UatOltp/-UatWh` params |
| Power BI (`tokoretail-sales.pbix`) | The **same mart** | Import mode, same server/database as the API | Power BI: Server `localhost\SQLEXPRESS`, Database `TokoRetailDW` |
| GitHub Actions (`ci.yml`) | Throwaway SQL container | `mssql/server:2022-latest` service container, SQL auth (SA), port 1433 — runs files 01/02/03/08 + pipeline + gate + app build | `.github\workflows\ci.yml` |
| `check-secrets.ps1` | The git tree | Scans tracked/untracked files for secret-looking strings; whitelisted placeholders only | `pipeline\check-secrets.ps1` (top of file) |

### 4.2 The data flow — journey of one order (the whole platform in 8 steps)

1. **Write** — a sale is recorded in the OLTP source: `TokoRetail.dbo.orders`
   + `order_items` (this is what `POST /api/orders` simulates — a POS/checkout).
2. **Land** — `run-pipeline.ps1` copies OLTP → `raw.*` with a `_loaded_at`
   stamp (faithful copy, no changes — raw is the source of truth).
3. **Stage** — `raw` → `stg` with proper types and cleaning (bad rows filtered).
4. **Transform** — `mart.sp_RefreshMart` truncate-loads the star schema:
   `dim_date`, `dim_customer`, `dim_product`, and `fact_sales` at its declared
   grain — **one row per order line**.
5. **Audit** — the run's row is closed as **SUCCESS** with counts in
   `ops.pipeline_runs` (or **FAILED** with the error message).
6. **Serve** — the API reads **only the mart** (3 queries) and the dashboard
   renders KPIs, trend, and top products; the Pipeline Monitor shows step 5.
7. **Gate** — `test-all.ps1` proves the mart matches the source (11 checks);
   only a green gate may be promoted.
8. **Promote & report** — `promote-to-uat.ps1` freezes the accepted state into
   `_UAT` databases; Power BI refreshes from the same mart and must show the
   identical numbers.

### 4.3 Naming & reference table (every name you will type)

| Thing | Value |
|---|---|
| SQL instance | `localhost\SQLEXPRESS` (service `MSSQL$SQLEXPRESS`; `SQLBrowser` = Automatic) |
| DEV databases | `TokoRetail` (OLTP) · `TokoRetailDW` (warehouse) |
| UAT databases | `TokoRetail_UAT` · `TokoRetailDW_UAT` (built only by promotion) |
| Warehouse schemas | `raw` → `stg` → `mart` (+ `ops` for audit) |
| Fact grain | `mart.fact_sales` — one row per **order line** (PK `order_line_id`) |
| App — DEV | http://localhost:5002 (default config) |
| App — UAT | http://localhost:5003 with `$env:ASPNETCORE_ENVIRONMENT='UAT'` (uses `appsettings.Uat.json`) |
| Auth (local) | Windows auth (`Trusted_Connection=True`) — SQL auth login `tokoretail_app` exists as the production pattern (`sql\07-security.sql`) but stays unused until Mixed Mode |
| Auth (CI) | SQL auth against the throwaway container (SA; throwaway password whitelisted in the scanner) |
| Backups | `backups\*.bak` (gitignored, 5 newest kept per DB) + `promotions.log` |
| Repo | https://github.com/ketyahuy/tokoretail-data-platform (public, `main`) |
| CI workflow | `.github\workflows\ci.yml` — 3 gates: secret scan → SQL+ELT+gate → app build |

### 4.4 The SQL files — what each one does and when to run it

| File | Creates / does | Run when |
|---|---|---|
| `01-oltp-setup.sql` | `TokoRetail` DB: 4 tables + seed data | First setup (and CI) |
| `02-warehouse-setup.sql` | `TokoRetailDW` DB: raw/stg/mart schemas + star DDL | First setup (and CI) |
| `03-transform-proc.sql` | `mart.sp_RefreshMart` (the ELT transform) | First setup (and CI) |
| `04-verify.sql` | Row counts + revenue reconciliation + orphan keys (human-readable) | Anytime you doubt the data; `test-all.ps1` prints it |
| `05-adf-support.sql` | `raw.sp_ResetRaw` — idempotent reload helper | Only for the Azure/ADF version |
| `06-write-procs.sql` | `sp_UpdateProductPrice` + `sp_AddOrder` — the app's write path | First setup (**required for the write demo**) |
| `07-security.sql` | Least-privilege login `tokoretail_app` + grants | Production pattern only (not needed locally) |
| `08-ops-audit.sql` | `ops.pipeline_runs` + `ops.vw_last_run` | First setup (monitoring reads it) |
| `09-quality-tests.sql` | The 11-check quality gate | Never by hand — `test-all.ps1` runs it |

---

## 5. Usage — the complete command reference

### 5.1 The golden rule (order of operations, always)

```
pipeline  →  gate  →  promote
(run-pipeline.ps1)  (test-all.ps1, exit 0)  (promote-to-uat.ps1)
```

A pipeline run without a green gate is untrusted data; a promotion without a
green gate is how bad data reaches acceptance. CI enforces the same rule.

### 5.2 Daily commands — DEV

```powershell
cd C:\Users\ketya\tokoretail-project\pipeline

.\run-pipeline.ps1        # land + transform + verify (audited)
.\test-all.ps1            # 11 checks; exit 0 = PASS
.\promote-to-uat.ps1      # freeze DEV into UAT (backup -> restore -> verify -> log)
```

Or skip the terminal entirely: the dashboard's **✍️ Write to Source** panel
does write → pipeline in one click, and **🩺 Pipeline Monitor** shows the
audit history.

### 5.3 UAT commands

```powershell
# Gate the UAT databases instead of DEV:
.\test-all.ps1 -WhDb TokoRetailDW_UAT -OltpDb TokoRetail_UAT

# Run the pipeline against UAT (only after promoting):
.\run-pipeline.ps1 -OltpDb TokoRetail_UAT -WhDb TokoRetailDW_UAT

# Start the app against UAT (different port so DEV keeps running):
cd ..\app\TokoRetailApp
$env:ASPNETCORE_ENVIRONMENT = 'UAT'
dotnet run --no-launch-profile --urls http://localhost:5003
```

`GET /api/health` reports which environment and OLTP database the app uses —
check it after every start.

### 5.4 Backup & restore (the data safety net)

```powershell
.\backup-db.ps1 -Database TokoRetail      # CHECKSUM-verified, keeps 5 newest
.\backup-db.ps1 -Database TokoRetailDW
.\restore-db.ps1 -Database TokoRetail     # shows backup date, asks YES first
.\restore-db.ps1 -Database TokoRetail -BackupFile ..\backups\<file>.bak -Force
```

Files land in `backups\` (gitignored). Git is the safety net for **code**;
backups are the safety net for **data**.

### 5.5 Starting / stopping the app

```powershell
# Start (DEV):
cd C:\Users\ketya\tokoretail-project\app\TokoRetailApp
dotnet run --no-launch-profile --urls http://localhost:5002

# Stop: Ctrl+C in that terminal (or close it)

# Health check from another terminal:
Invoke-RestMethod http://localhost:5002/api/health
```

### 5.6 Running SQL files by hand

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\04-verify.sql     # any file in sql\
```

Splits on `GO` and runs each batch (like SSMS) — no sqlcmd needed. Relative
`-File` paths resolve against the `pipeline\` folder.

### 5.7 Secret scan (before any commit, and on every push)

```powershell
.\check-secrets.ps1        # exit 0 = clean; CI runs this as gate 1
```

### 5.8 CI on GitHub

```powershell
git push                                             # triggers all 3 gates
gh run list --repo ketyahuy/tokoretail-data-platform --limit 3
gh run watch <id> --repo ketyahuy/tokoretail-data-platform --exit-status
gh run view <id> --log-failed                        # when red: exact step + error
```

Gate timings to expect: secret scan ~10s · SQL+ELT+gate ~35s · app build ~40s.

---

## 6. Health checklist — what "everything works" looks like

Run through this after any change (or every morning — `RUNBOOK.md` §morning routine):

| # | Check | Command / place | Healthy means |
|---|---|---|---|
| 1 | SQL services | `Get-Service 'MSSQL$SQLEXPRESS', SQLBrowser` | Both **Running** |
| 2 | App alive | `Invoke-RestMethod http://localhost:5002/api/health` | status ok, environment **DEV** |
| 3 | Baseline | Dashboard KPI cards | **60 / 67,948,000 / 453** |
| 4 | Pipeline | Dashboard Pipeline Monitor, or `ops.pipeline_runs` | Latest row **SUCCESS** |
| 5 | Quality gate | `.\test-all.ps1; echo $LASTEXITCODE` | 11/11 PASS, exit **0** |
| 6 | CI | Repo badge / `gh run list` | Latest run **success** |

If all six are green, the platform is provably healthy — that sentence is
itself an interview answer.

---

## 7. When something breaks

| Symptom | First fix | Deep reference |
|---|---|---|
| Dashboard shows "API error" | SQL Server stopped → `services.msc` → start *SQL Server (SQLEXPRESS)* | `RUNBOOK.md` |
| Every connection fails (error 26/40/timeout) but the service shows *Running* | Engine hung inside the service → **admin** PowerShell: `Restart-Service 'MSSQL$SQLEXPRESS' -Force` | `RUNBOOK.md` |
| `dotnet` not found | New terminal, or full path `"C:\Program Files\dotnet\dotnet.exe"` | §2.4 above |
| Scripts blocked ("running scripts is disabled") | `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` | §2.4 above |
| Write panel: *procedure not found* | You skipped step 5 → run `sql\06-write-procs.sql` | §3 step 5 |
| Pipeline prints *Audit: SKIPPED* | Run `sql\08-ops-audit.sql` once | §3 step 6 |
| `test-all.ps1` exits 1 | Read the FAIL row — it names the check; fix source or pipeline, re-run | `pipeline\BUILD-STEP-BY-STEP.md` |
| KPIs look wrong after a write demo | Set the price back → **Run pipeline only** (truncate-load recomputes everything) | `DEMO-REHEARSAL.md` Act 3 |
| CI red | `gh run view <id> --log-failed` — the gate tells you exactly which step | §5.8 |
| Power BI can't connect | Server = `localhost\SQLEXPRESS`, Database = `TokoRetailDW`, mode **Import** | `powerbi\README.md` |

---

## 8. Document map — which doc answers what

| You want to... | Read |
|---|---|
| Get running on a new machine / know the versions | **this document** |
| See the project at a glance, find a file | `README.md` |
| Understand *why* every choice was made (the story) | `PROJECT-REPORT.md` |
| Rebuild one folder click-by-click | that folder's `BUILD-STEP-BY-STEP.md` (`sql\`, `pipeline\`, `app\`, `powerbi\`, `azure\`) |
| Operate day-to-day / handle an incident | `docs\RUNBOOK.md` |
| Understand dev vs UAT | `docs\ENVIRONMENTS.md` |
| Understand the security model | `docs\SECURITY.md` |
| Know what every table/column means | `docs\DATA-DICTIONARY.md` |
| See the 8 architecture decisions written down | `docs\decisions\` (ADRs) |
| Practise the demo / prep the interview | `docs\DEMO-REHEARSAL.md` + `docs\INTERVIEW-CHEATSHEET.md` |
| Go to Azure for real | `docs\AZURE-PRODUCTION.md` + `azure\BUILD-STEP-BY-STEP.md` |