# 🛍️ TokoRetail Data Platform — Interview Project

[![CI](https://github.com/ketyahuy/tokoretail-data-platform/actions/workflows/ci.yml/badge.svg)](https://github.com/ketyahuy/tokoretail-data-platform/actions/workflows/ci.yml)

A complete, end-to-end **data engineering mini-platform** built as the interview
capstone for the *Programmer & Data Engineer* role (see
`azure-data-engineering-guide/` chapters 19–21). It demonstrates the full
lifecycle: **OLTP source → ELT pipeline → warehouse (raw/stg/mart) → star
schema → API + Power BI dashboards**, with a ready-to-deploy **Azure +
Data Factory** version of the same pipeline.

```
┌─────────────┐  extract+land   ┌──────────────────────────────┐
│  TokoRetail │ ──────────────► │  TokoRetailDW                │
│  (OLTP)     │  cross-db INSERT│  raw ─► stg ─► mart          │
│  4 tables   │                 │  (sp_RefreshMart, T-SQL)     │
└─────────────┘                 └──────┬──────────────┬────────┘
     local: run-pipeline.ps1           │              │
     cloud: ADF pl_elt (nightly) ──────┘              │
                                    3 queries         │ 4 mart tables
                                 ┌────────────────▼───────────────┐
                                 │   .NET 8 API + Dapper          │
                                 │   + HTML/JS dashboard (:5002)  │
                                 └────────────────┬───────────────┘
                              ┌───────────────────▼──────────────┐
                              │   Power BI Desktop               │
                              │   (same star schema, DAX KPIs)   │
                              └──────────────────────────────────┘
```

## Skill coverage (the job posting → where it lives here)

| Posting requirement | Demonstrated by |
|---|---|
| **ETL / ELT** | `pipeline/run-pipeline.ps1` (local) + `azure/adf/pl-elt.json` (cloud) — land raw, transform in SQL |
| **Data warehousing** | `sql/02-warehouse-setup.sql` — raw / stg / mart layers, `sql/04-verify.sql` reconciliation |
| **Data modeling** | Star schema: `dim_date`, `dim_customer`, `dim_product`, `fact_sales` (declared grain: one row per order line) |
| **Azure cloud services** | `azure/main.bicep` — Azure SQL, Data Lake storage (Gen2), Data Factory, managed identity |
| **Azure Data Factory** | `azure/adf/` — ForEach+Copy pipeline, stored-proc activities, schedule trigger, import guide |
| **Microsoft Power BI** | `powerbi/` — **built & verified `tokoretail-sales.pbix`** (KPI card + trend + top-products, same mart as the API) + DAX measures + build guide |
| **Programming (.NET)** | `app/TokoRetailApp/` — Minimal API + Dapper + vanilla JS dashboard + **source-system write demo** (type a price/order → OLTP → pipeline → whole flow updates) |
| **Data quality & monitoring** | `sql/09-quality-tests.sql` (11-check gate) + `pipeline/test-all.ps1` (exit-code gate) + `ops.pipeline_runs` audit + dashboard Pipeline Monitor |
| **Version control & CI/CD** | Git repo with per-phase commits + `.github/workflows/ci.yml` — 3 gates on every push: secret scan → ELT + 11-check quality gate on a throwaway SQL container → app build |
| **Operations & documentation** | `docs/RUNBOOK.md` (incident response) + `docs/DATA-DICTIONARY.md` + `docs/decisions/` (8 ADRs) + `backup-db.ps1` / `restore-db.ps1` |

## What's inside

| Path | What it is | Guide chapter |
|---|---|---|
| `.github/workflows/ci.yml` | CI: 3 gates on every push — secret scan → SQL setup + ELT + 11-check quality gate (throwaway container) → app build | — |
| `sql/01-oltp-setup.sql` | Source system: 4 tables + sample data | Ch. 02 |
| `sql/02-warehouse-setup.sql` | Warehouse: `raw` / `stg` / `mart` schemas, star DDL | Ch. 20 §3–4 |
| `sql/03-transform-proc.sql` | `mart.sp_RefreshMart` — the whole "T" of ELT | Ch. 20 §5 |
| `sql/04-verify.sql` | Row counts, revenue reconciliation, orphan keys | Ch. 20 §6 |
| `sql/05-adf-support.sql` | `raw.sp_ResetRaw` — idempotent reload helper for ADF | Ch. 20 §5 |
| `sql/06-write-procs.sql` | `sp_UpdateProductPrice` + `sp_AddOrder` — the app's only write path | — |
| `sql/07-security.sql` | Least-privilege SQL login `tokoretail_app` (production pattern) | — |
| `sql/08-ops-audit.sql` | Pipeline audit table `ops.pipeline_runs` + `ops.vw_last_run` | — |
| `sql/09-quality-tests.sql` | Data quality gate: 11 automated PASS/FAIL checks + verdict | — |
| `pipeline/run-pipeline.ps1` | Orchestrates land → transform → verify (every run audited) | Ch. 20 §5 |
| `pipeline/invoke-sqlfile.ps1` | Runs `.sql` files without sqlcmd (splits on GO, prints results) | — |
| `pipeline/test-all.ps1` | Quality-gate runner: 11 checks, exit 0 = PASS / 1 = FAIL | — |
| `pipeline/check-secrets.ps1` | Secret scanner: blocks secret-looking strings from entering git (exit 0 = clean) | — |
| `pipeline/promote-to-uat.ps1` | Promotes dev → UAT: backup → restore → verify, logs every promotion | — |
| `pipeline/backup-db.ps1` | Safety backup of any database (CHECKSUM, keeps 5 newest) | — |
| `pipeline/restore-db.ps1` | Restore from a `.bak` (shows backup date, asks YES first) | — |
| `docs/FROM-ZERO.md` | **The operational manual:** tools + exact versions, install-from-zero, full startup sequence with expected results, integration map, complete usage reference | all |
| `docs/ENVIRONMENTS.md` | DEV vs UAT: promotion flow, per-environment app configs, acceptance test | — |
| `docs/SECURITY.md` | Security model: least privilege, write procs, secrets handling | — |
| `docs/RUNBOOK.md` | Operations: start/stop, monitoring, incident response, backup/restore | — |
| `docs/DEMO-REHEARSAL.md` | Interview demo script: 5-act walkthrough with expected results, Q&A, recovery, numbers to memorise | — |
| `docs/INTERVIEW-CHEATSHEET.md` | The one-page version: 30-second pitch, numbers, "why X not Y", demo beats, emergency fixes | — |
| `docs/DATA-DICTIONARY.md` | Every table + column, grain, keys, cross-database key map | — |
| `docs/decisions/` | ADRs — the 8 architecture decisions with context & consequences | — |
| `docs/AZURE-PRODUCTION.md` | Production-readiness checklist — what changes when a real subscription exists | — |
| `app/TokoRetailApp/` | ASP.NET Core Minimal API + Dapper + dashboard | Ch. 21, Ch. 16–18 |
| `powerbi/tokoretail-sales.pbix` | **Built Power BI report** (KPI card, trend line, top-products bar) — verified 60 / 67,948,000 / 453 | Ch. 08–09 |
| `powerbi/` | Build guide + `measures.dax` (connects to the mart) | Ch. 08–09 |
| `azure/main.bicep` | IaC: Azure SQL (OLTP+DW), Data Lake storage, Data Factory | Ch. 11–12 |
| `azure/deploy.ps1` | One-command Azure deployment (needs CLI + subscription) | Ch. 11 |
| `azure/adf/` | Importable ADF pipeline, datasets, linked services, trigger | Ch. 14 |
| `PROJECT-REPORT.md` | Deep from-scratch reference: setup, flow, every file, verified numbers, lessons | all |
| `COMPLETE-PROJECT-LEARNING-GUIDE.md` | Beginner-friendly file-by-file walkthrough (WHAT/WHY/HOW) + glossary + interview Qs | all |

> **Every folder has a `BUILD-STEP-BY-STEP.md`** — click-by-click rebuild
> guides: `sql\`, `pipeline\`, `app\`, `powerbi\`, `azure\`.

## Prerequisites

> **New to this project? Start with [`docs/FROM-ZERO.md`](docs/FROM-ZERO.md)** —
> tools with exact versions, install commands, the full startup sequence with
> expected results, and how every piece integrates.

- **SQL Server** (Express or Developer) — instance `localhost\SQLEXPRESS`
- **.NET 8 SDK** — https://dotnet.microsoft.com/download/dotnet/8.0
- **Power BI Desktop** (optional, for the BI report) — `winget install Microsoft.PowerBI`
- **Azure CLI + subscription** (optional, for the cloud deploy) — https://aka.ms/installazurecli

## Run it (8 commands)

```powershell
cd pipeline

# 1-4. Create source DB, warehouse, transform proc, and write procs (no sqlcmd needed)
.\invoke-sqlfile.ps1 -File ..\sql\01-oltp-setup.sql
.\invoke-sqlfile.ps1 -File ..\sql\02-warehouse-setup.sql
.\invoke-sqlfile.ps1 -File ..\sql\03-transform-proc.sql
.\invoke-sqlfile.ps1 -File ..\sql\06-write-procs.sql

# 5. Create the pipeline audit table (one-time; monitoring reads it)
.\invoke-sqlfile.ps1 -File ..\sql\08-ops-audit.sql

# 6. Run the pipeline (audit -> land -> transform -> verify)
.\run-pipeline.ps1

# 7. Gate it: 11 quality checks, exit 0 = PASS
.\test-all.ps1

# 8. Start the app -> open http://localhost:5002
cd ..\app\TokoRetailApp
dotnet run
```

> Prefer a GUI? Open the `.sql` files in SSMS / Azure Data Studio instead —
> `invoke-sqlfile.ps1` just splits them on `GO` and runs each batch, like SSMS.

## Environments: dev & UAT

Real-team pattern: **dev** is where changes are built and tested; **UAT** is a
frozen acceptance copy nobody develops in. Promotion = backup dev → restore as
UAT → verify:

```powershell
cd pipeline
.\promote-to-uat.ps1
```

Run the app against each environment (full flow: `docs/ENVIRONMENTS.md`):

```powershell
cd app\TokoRetailApp
dotnet run --no-launch-profile --urls http://localhost:5002   # DEV (default)
$env:ASPNETCORE_ENVIRONMENT = 'UAT'                           # UAT
dotnet run --no-launch-profile --urls http://localhost:5003
```

`GET /api/health` reports which environment and OLTP database the app uses.

## Security

Three rules (full model: `docs/SECURITY.md`):

1. **Least privilege** — prod login `tokoretail_app` (`sql/07-security.sql`)
   can only SELECT the OLTP source, load `raw`, and EXECUTE two procedures.
2. **Writes go through stored procedures only** (`sql/06-write-procs.sql`) —
   validation lives in the database; the API is a thin door.
3. **Secrets never in git** — config layers end in environment variables;
   Azure artifacts use placeholders / Key Vault / managed identity. CI
   enforces this on every push (`pipeline/check-secrets.ps1`).

## Quality gate & monitoring

- **Gate** — `sql\09-quality-tests.sql` runs **11 automated checks** (row
  counts vs source, revenue/units reconciliation, orphan keys, NULLs,
  duplicate order lines, value sanity, mart not empty). `pipeline\test-all.ps1`
  runs them and prints a verdict: **exit 0 = PASS, 1 = FAIL** — *no green
  gate, no promotion*.
- **Audit** — every pipeline run (from the script *or* the dashboard button)
  records one row in `ops.pipeline_runs`: start/finish, `RUNNING →
  SUCCESS/FAILED`, counts, error message.
- **Monitor** — the dashboard's **🩺 Pipeline Monitor** panel shows the last
  5 runs (status badges, counts, revenue); `GET /api/health` and
  `GET /api/pipeline/status` expose the same table.
- **CI** — `.github/workflows/ci.yml` runs the same gates on every push:
  secret scan → full ELT + 11-check quality gate against a throwaway SQL
  Server container → app build. A failed gate blocks the merge; a green
  gate is the same "safe to promote" signal as locally.

## Operations

- **Runbook** — `docs/RUNBOOK.md`: morning routine, daily commands, what
  "healthy" looks like (60 / 67,948,000 / 453), incident response for every
  failure mode, scheduled-run pattern.
- **Data dictionary** — `docs/DATA-DICTIONARY.md`: every table and column,
  the declared grain, the cross-database key map.
- **ADRs** — `docs/decisions/`: the 8 architecture decisions (ELT, star
  schema, truncate-load, dev/UAT, write procs, quality gate, audit, config
  layers) with context and consequences — the interview answers, written
  down.
- **Backup & restore** — safety net for data (git is the safety net for
  code):

  ```powershell
  cd pipeline
  .\backup-db.ps1 -Database TokoRetail     # CHECKSUM-verified, keeps 5 newest
  .\restore-db.ps1 -Database TokoRetail    # shows backup date, asks YES first
  ```

  Files land in `backups\` (gitignored).

## API endpoints

| Endpoint | Returns | Consumed by |
|---|---|---|
| `GET /api/health` | liveness probe + environment + last pipeline run | monitoring |
| `GET /api/sales/summary` | orders, revenue, units (KPI cards) | dashboard |
| `GET /api/sales/monthly` | revenue per year-month (trend chart) | dashboard |
| `GET /api/sales/top` | top 5 products by revenue | dashboard |
| `GET /api/catalog` | customers + products (write-form dropdowns) | dashboard |
| `GET /api/pipeline/status` | last 5 runs from `ops.pipeline_runs` | Pipeline Monitor panel |

**Writes (source-system demo — OLTP + the real pipeline):**

| Endpoint | What it does |
|---|---|
| `POST /api/products/price` | Updates a product's unit price **in the OLTP source**. `sp_RefreshMart` re-prices every fact row of that product, so one UPDATE changes revenue across the whole mart. |
| `POST /api/orders` | Inserts a new order (header + line item) **into the OLTP source** — exactly what a POS/checkout app would do. |
| `POST /api/pipeline/run` | Runs the **real ELT pipeline** (same SQL as `pipeline\run-pipeline.ps1`): audit row → land OLTP→raw, `sp_RefreshMart`, return per-stage row counts. |

The dashboard's **✍️ Write to Source** panel chains these: type a price or a
new order → write hits OLTP → pipeline re-lands raw → stg → mart → KPI cards
glow and every number updates for real. This is the whole architecture in one
click: *change the source, watch the flow.* (Power BI sees the same change
after its next refresh — Import mode.)

The read endpoints touch **only `mart`** — analytics never queries OLTP or
raw. The write endpoints above are the deliberate exception: they act as the
source system's data-entry point.
Power BI reads the same mart (see `powerbi/README.md`).

## Going cloud (Azure + Data Factory + Power BI)

1. `cd azure` → `.\deploy.ps1` (Azure CLI + a free-account subscription).
2. Run `sql\01`–`03` + `sql\05` against the deployed Azure SQL (Azure Data
   Studio / SSMS connection from the deploy outputs).
3. Import `azure\adf\` into the Data Factory (order + details:
   `azure\adf\README.md`), debug-run `pl_elt`.
4. Point Power BI at the Azure SQL server (`powerbi\README.md` step 1).

Same pipeline, same star schema, same numbers — only the orchestration
changes from a PowerShell script to a scheduled ADF pipeline.

## Design decisions (the interview answers)

1. **ELT, not ETL** — land raw first, transform in SQL (`sp_RefreshMart`).
   Raw is the source of truth; the pipeline is reprocessable and auditable.
2. **Three layers** — `raw` (faithful copy + `_loaded_at`), `stg` (typed &
   cleaned), `mart` (star schema). Each layer has one job.
3. **Declared grain** — `fact_sales` is **one row per order line**; every
   consumer aggregates *up* from that grain, never down.
4. **Verification built in** — `04-verify.sql` reconciles mart revenue against
   OLTP revenue and checks for orphan foreign keys. A pipeline that can't
   prove its own correctness isn't done.
5. **Quality gate with an exit code** — `test-all.ps1` turns 11 data-quality
   checks into a machine-readable verdict (0 = PASS). CI/CD and promotion
   scripts check that code, not a human's eyes.
6. **Config separated from code** — connection string lives in
   `appsettings.json`; the app authenticates with the least privilege it
   needs (read-only mart access in production).
7. **One warehouse, many consumers** — the API and Power BI query the same
   mart and must show identical numbers (60 / 67,948,000 / 453 on seed data).

## Known simplifications (say these out loud in the interview)

- Surrogate keys are the natural keys (fine at this scale; production would
  use IDENTITY + SCD Type 2 — Ch. 13).
- Single server, single user, trusted connection locally (production: Azure
  SQL + managed identity + key vault — the Bicep already wires managed
  identity for ADF).
- No incremental loads — full truncate-refresh is fine for this data volume
  (production: watermark on `_loaded_at`, Ch. 14).
- ADF artifacts are import-ready but not deployed (no subscription yet);
  `azure/deploy.ps1` closes that gap in one command.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Cannot open database "TokoRetailDW"` | Run steps 1–2 first |
| Dashboard shows "API error" | Check SQL Server is running; verify connection string in `appsettings.json` |
| `dotnet` not found | Install .NET 8 SDK, restart the terminal |
| `/api/sales/*` returns 500 "not supported on this platform" | `Microsoft.Data.SqlClient` 8.x ships no net8.0 assets — the csproj pins **5.2.2** for this reason |
| Chart empty but KPIs fine | Browser console — usually a CDN (Chart.js) network block |
| Pipeline prints *Audit: SKIPPED* | Run `sql\08-ops-audit.sql` once — the pipeline works without it, but nothing is recorded |
| `test-all.ps1` exits 1 | Read the FAIL rows — fix the data or the pipeline, re-run, and only then promote |
| Power BI can't connect to `localhost\SQLEXPRESS` | Use **Server** = `localhost\SQLEXPRESS`, **Database** = `TokoRetailDW`, data mode **Import** |
| Every connection fails (error 26 / 40 / timeout) but the service shows *Running* | The engine hung inside the service — restart it from an **admin** PowerShell: `Restart-Service 'MSSQL$SQLEXPRESS' -Force` |