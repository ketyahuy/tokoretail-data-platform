# 📋 TokoRetail Data Platform — Complete Project Report

*The full from-scratch story: what was set up, why, what every file means, how
data flows, and the exact steps — with explanations at every step.*

> This document is the deep reference for the project. `README.md` is the
> quick-start runbook; this report explains **everything behind it**.
> Built and verified: 2026-12-13.

## Contents

1. [What this project is](#1-what-this-project-is)
2. [Environment setup — what was installed & why](#2-environment-setup)
3. [Architecture & data flow](#3-architecture--data-flow)
4. [Database walkthrough — `sql/` step by step](#4-database-walkthrough)
5. [Pipeline scripts — `pipeline/`](#5-pipeline-scripts)
6. [The .NET app — `app/TokoRetailApp/`](#6-the-net-app)
7. [Azure artifacts — `azure/`](#7-azure-artifacts)
8. [Power BI — `powerbi/`](#8-power-bi)
9. [Complete file inventory — every file's meaning](#9-file-inventory)
10. [From-scratch runbook — exact commands in order](#10-from-scratch-runbook)
11. [Verified numbers & test results](#11-verified-numbers--test-results)
12. [Gotchas & lessons learned](#12-gotchas--lessons-learned)

---

## 1. What this project is

A complete, end-to-end **data engineering mini-platform** built as the
interview capstone for a *Programmer & Data Engineer* role. It simulates a
real retail company — **TokoRetail** — and demonstrates the full data
lifecycle:

```
OLTP source → ELT pipeline → warehouse (raw/stg/mart) → star schema
            → API + web dashboard + Power BI
```

**Business scenario:** TokoRetail sells office/home supplies — 12 customers,
15 products, 60 orders (150 line items) across 2026. The platform must answer:
*how much revenue? which products sell best? what is the monthly trend?* —
and **prove the same numbers appear everywhere** (API, web dashboard,
Power BI). That consistency is the whole point of a warehouse.

**Posting requirement → where it is demonstrated:**

| Requirement | Where |
|---|---|
| ETL / ELT | `sql/03-transform-proc.sql`, `pipeline/run-pipeline.ps1`, `azure/adf/pl-elt.json` |
| Data warehousing | `sql/02-warehouse-setup.sql` (raw/stg/mart layers) |
| Data modeling | Star schema: `fact_sales` + `dim_date`/`dim_customer`/`dim_product` |
| SQL | everything in `sql/` — DDL, DML, stored procs, reconciliation |
| Azure | `azure/main.bicep` + `azure/deploy.ps1` (deploy-ready IaC) |
| Data Factory | `azure/adf/` — pipeline, trigger, datasets, linked services |
| Power BI | `powerbi/tokoretail-sales.pbix` — built & verified |
| Programming (.NET) | `app/TokoRetailApp/` — Minimal API + Dapper + JS dashboard |

---

## 2. Environment setup

Everything runs on Windows and was installed with `winget` (Windows Package
Manager). SQL Server lives at instance `localhost\SQLEXPRESS`.

### 2.1 SQL Server 2022 Express

- **What:** the free edition of SQL Server (10 GB-per-database cap — the whole
  project uses ~1 MB).
- **Why:** it hosts **both** databases — the OLTP source (`TokoRetail`) and
  the warehouse (`TokoRetailDW`). Express is fine for learning and interviews.
- **How:** installed via winget / the SQL Server installation center
  (`winget search "SQL Server Express"` to find the current id).
- **Result:** Windows service `MSSQL$SQLEXPRESS` running; connect with
  `localhost\SQLEXPRESS`, Windows authentication.
- **Note:** `sqlcmd` was **not** installed, so the project ships its own
  runner: `pipeline\invoke-sqlfile.ps1` (uses the .NET `System.Data.SqlClient`
  that ships with Windows PowerShell — zero extra dependencies).

### 2.2 .NET SDK 8.0.428 (LTS)

- **What:** the .NET 8 Long-Term-Support SDK — compiler + runtime for the
  web app.
- **Why:** the posting requires programming in .NET; 8 is the current LTS.
- **Gotcha:** right after install, `dotnet` may not be on the current
  shell's PATH. Use the full path `"C:\Program Files\dotnet\dotnet.exe"`,
  or open a new terminal.

### 2.3 Power BI Desktop 2.160 (Nov 2026 release)

- **What:** Microsoft's free desktop BI tool; produces `.pbix` reports.
- **How:** `winget install Microsoft.PowerBI`.
- **Why:** the posting requires Power BI; the report connects to the **same
  mart** as the API — one warehouse, two consumers.

### 2.4 NuGet packages (inside the app)

| Package | Version | Why |
|---|---|---|
| Dapper | 2.1.100 | Micro-ORM: maps SQL result rows straight into C# `record` types in one line — less boilerplate than EF Core for read-only analytics |
| Microsoft.Data.SqlClient | **5.2.2 (pinned!)** | The SQL client. **8.x is unusable here**: it ships no net8.0 assets and its netstandard2.0 shim throws `PlatformNotSupportedException` on .NET 8. The pin is a real-world dependency lesson (see §12). |

### 2.5 Azure — artifacts only, no subscription (yet)

The Bicep template, deploy script, and Data Factory JSON are written and
validated but **not deployed** (no subscription was used). Deploying later is
a ~10-minute job with a free account — see §7.

---

## 3. Architecture & data flow

### 3.1 Big picture

```
┌─────────────┐   extract + land    ┌───────────────────────────────┐
│  TokoRetail │ ──────────────────► │  TokoRetailDW                 │
│  (OLTP)     │  cross-db INSERT    │  raw ──► stg ──► mart         │
│  4 tables   │                     │  (mart.sp_RefreshMart, T-SQL) │
└──────┬──────┘                     └───────┬───────────────┬───────┘
       │                                    │               │
       │ writes (demo POS)                  │ 5 queries     │ 4 mart tables
       ▼                                    ▼               ▼
┌─────────────────────────────────────────────────────────────────────┐
│                .NET 8 Minimal API + Dapper  (app/)                  │
│  GET  /api/sales/*        → reads the MART only                     │
│  POST /api/orders, /api/products/price → writes the OLTP source     │
│  POST /api/pipeline/run   → runs the REAL ELT (land + transform)    │
└───────────────┬─────────────────────────────┬───────────────────────┘
                │ JSON                        │ (same mart, Import mode)
                ▼                             ▼
┌───────────────────────────────┐  ┌────────────────────────────────┐
│ Web dashboard (wwwroot/)      │  │ Power BI tokoretail-sales.pbix │
│ KPI cards · trend · top 5 ·   │  │ KPI card · trend line ·        │
│ ✍️ write-to-source panel      │  │ top-products bar               │
└───────────────────────────────┘  └────────────────────────────────┘
```

### 3.2 The two paths — reads vs writes

**Read path (analytics):** dashboard → API → **`mart` only**. The API never
queries OLTP or raw for analytics. This is the *single source of truth* rule:
every consumer reads the same star schema and must show the same numbers
(60 / 67,948,000 / 453 on seed data).

**Write path (source-system demo):** the dashboard's **✍️ Write to Source**
panel → `POST /api/orders` or `POST /api/products/price` → writes go to the
**OLTP source** (exactly what a real POS/checkout app does) →
`POST /api/pipeline/run` → the **real ELT** (land OLTP→raw, then
`sp_RefreshMart`) → mart updated → dashboard auto-refreshes → KPI cards
**glow** because their numbers genuinely changed. One click demonstrates the
entire architecture: *change the source, watch the flow.*

### 3.3 Why three layers (raw / stg / mart)

| Layer | Job | Rules |
|---|---|---|
| **raw** | Faithful copy of the OLTP tables + a `_loaded_at` stamp | No cleaning, no type changes. If a transform has a bug, you reprocess from raw instead of re-extracting from the source. Auditable. |
| **stg** | Typed & cleaned staging (PKs, NOT NULL, WHERE filters) | Only the transform step reads/writes it. Bad rows are filtered here, never in the mart. |
| **mart** | Star schema for consumers | `fact_sales` (measures) + `dim_date` / `dim_customer` / `dim_product` (context). Denormalized for fast BI queries. |

### 3.4 The declared grain — the most important modeling decision

`mart.fact_sales` = **one row per order line**. This was declared *before*
writing any DDL. Every consumer aggregates **up** from that grain
(`SUM(line_revenue)`, `COUNT(DISTINCT order_id)`, `SUM(qty)`) — never down.
If the grain is ambiguous, every downstream number becomes debatable.

### 3.5 Why ELT, not ETL

Data is **landed raw first** (Extract + Load), then **transformed inside the
warehouse** with version-controlled SQL (`sp_RefreshMart`). Benefits:
reprocessable (raw is the source of truth), auditable (`_loaded_at`), and the
transform lives in Git instead of click-ops or scattered code. This is the
modern default — and the same transform runs locally *and* in Azure.

---

## 4. Database walkthrough

Run order matters: **01 → 02 → 03 → 05**, and **04** any time afterwards.
Each file is safe to re-run (01/02 drop & recreate their database — that
resets the demo data).

### 4.1 `sql/01-oltp-setup.sql` — the source system

Creates database **`TokoRetail`** with four normalized (3NF) tables — the
shape transactional systems use:

| Table | Key columns | Notes |
|---|---|---|
| `dbo.customers` | `customer_id` IDENTITY PK | name, city, email (UNIQUE), signup_date, `segment` (Retail/Member/Corporate — added so the mart's `dim_customer` has something to carry) |
| `dbo.products` | `product_id` IDENTITY PK | name, category, `unit_price` with `CHECK (unit_price >= 0)` |
| `dbo.orders` | `order_id` IDENTITY PK | FK → customers, `order_date DATE`, `status` (pending/shipped/completed) |
| `dbo.order_items` | `order_item_id` IDENTITY PK | FK → orders + products, `qty` with `CHECK (qty > 0)` |

**Design point — `order_items` has NO price column.** An order line stores
*what* and *how many*; the price is resolved from the product catalog at
transform time. That's realistic (price lives in the product master), and it
has a consequence you'll see in the demo: updating a product's price
re-prices **every** fact row of that product on the next pipeline run.

**Sample data:** 12 customers (5 cities, 3 segments), 15 products (4
categories), 60 orders spread across 2026 (random customer/date/status via
`NEWID()` + `CHECKSUM`), and 1–4 line items per order (~150 total). Ends with
a quick-check `SELECT` of row counts per table.

**Key concept — OLTP vs warehouse:** OLTP is normalized for fast *writes*
without duplication; the mart is denormalized (star) for fast *reads*. Same
business, two shapes — that's the core reason warehouses exist.

### 4.2 `sql/02-warehouse-setup.sql` — the warehouse

Creates database **`TokoRetailDW`** with three schemas. Each `CREATE SCHEMA`
sits **alone in its own `GO` batch** (a T-SQL parser requirement — see §12).

- **raw** — the four OLTP tables copied faithfully, loose types on purpose,
  plus `_loaded_at DATETIME2 DEFAULT SYSUTCDATETIME()` (when did this row
  land? auditability).
- **stg** — same tables but typed & constrained: PRIMARY KEYs, NOT NULLs.
- **mart** — the star schema:

| Table | Shape | Notes |
|---|---|---|
| `dim_date` | `date_key INT` PK (`20260115` format), full_date, year, month, quarter, day_name | A calendar dimension — lets BI tools slice by time |
| `dim_customer` | `customer_key` PK, name, city, segment | Key = source id (natural key; production would use surrogates + SCD Type 2) |
| `dim_product` | `product_key` PK, name, category, unit_price | |
| `fact_sales` | **grain: one row per order line** | `order_line_id` PK, `order_id` (kept so we can `COUNT(DISTINCT)`), FKs to all three dims + date, `qty`, `unit_price`, and a **computed column** `line_revenue AS (qty * unit_price)` — revenue can never drift from its inputs |

### 4.3 `sql/03-transform-proc.sql` — the "T" in ELT

`CREATE OR ALTER PROCEDURE mart.sp_RefreshMart` — a full, idempotent rebuild:

1. **raw → stg:** truncate each stg table, then `INSERT ... SELECT` with
   cleaning filters (`WHERE customer_id IS NOT NULL`, `qty > 0`,
   `unit_price >= 0`…). Bad rows die here.
2. **FK-safe order:** `DELETE FROM mart.fact_sales` **first**, then the
   dimensions — `TRUNCATE` fails on tables referenced by FK constraints, so
   the proc uses `DELETE` (see §12).
3. **dim_date rebuild:** dynamic range — Jan 1 of the earliest order year to
   Dec 31 of the latest, generated by a recursive CTE with
   `OPTION (MAXRECURSION 0)`. New orders in a new year extend the calendar
   automatically.
4. **Fact rebuild:** one `INSERT ... SELECT` joining
   `stg.order_items → orders → customers → products` at the declared grain.
   `unit_price` comes from the **current** catalog — the mechanism behind the
   price-update demo.

**Why a stored procedure?** Version-controlled, re-runnable, and callable
from anywhere — PowerShell, Azure Data Factory, even the app's
`/api/pipeline/run` endpoint. The *same* transform runs locally and in the
cloud.

### 4.4 `sql/04-verify.sql` — proof of correctness

Reconciliation queries (run after any pipeline):

- **Row counts** raw vs OLTP source, per table — must match (12/15/60/150).
- **Revenue:** OLTP `SUM(qty × unit_price)` vs mart `SUM(line_revenue)` →
  verdict `MATCH` / `MISMATCH`.
- **Orphan check:** fact rows pointing at missing dimension rows — must be 0.
- **Consumer views:** the summary / monthly / top-products numbers the
  dashboard must show.

**Rule: a pipeline that can't prove its own correctness isn't done.**

### 4.5 `sql/05-adf-support.sql` — cloud helper

`raw.sp_ResetRaw` — truncates the four raw tables so the ADF Copy activities
can reload them idempotently (land = truncate + copy). The local pipeline
does truncate+insert inline; in ADF the truncate becomes a stored-proc
activity and the copy becomes Copy activities.

### 4.6 How to run them

```powershell
cd C:\Users\ketya\tokoretail-project\pipeline
powershell -NoProfile -ExecutionPolicy Bypass -File .\invoke-sqlfile.ps1 -File ..\sql\01-oltp-setup.sql
powershell -NoProfile -ExecutionPolicy Bypass -File .\invoke-sqlfile.ps1 -File ..\sql\02-warehouse-setup.sql
powershell -NoProfile -ExecutionPolicy Bypass -File .\invoke-sqlfile.ps1 -File ..\sql\03-transform-proc.sql
powershell -NoProfile -ExecutionPolicy Bypass -File .\invoke-sqlfile.ps1 -File ..\sql\05-adf-support.sql
```

`-ExecutionPolicy Bypass` because the system policy blocks scripts by
default. Prefer a GUI? Open the same `.sql` files in SSMS / Azure Data
Studio — `invoke-sqlfile.ps1` just splits on `GO` and runs each batch, like
SSMS does.

---

## 5. Pipeline scripts

### 5.1 `pipeline/run-pipeline.ps1` — the local ELT

Three steps, mirroring exactly what the cloud pipeline does:

1. **Extract + land:** cross-database `INSERT ... SELECT` from
   `TokoRetail.dbo.*` → `TokoRetailDW.raw.*`, all four tables inside
   `BEGIN TRANSACTION ... COMMIT` — truncate-load: idempotent and
   all-or-nothing.
2. **Transform:** `EXEC mart.sp_RefreshMart` (raw → stg → mart).
3. **Verify:** prints row counts, months covered, and mart revenue.

Uses `System.Data.SqlClient` (built into Windows PowerShell) — no extra
tools. Parameters: `-Server`, `-OltpDb`, `-WhDb` (defaults match this
machine).

### 5.2 `pipeline/invoke-sqlfile.ps1` — the sqlcmd substitute

Reads a `.sql` file, splits it on `GO` batch separators (SSMS semantics),
executes each batch on the instance. Exists because `sqlcmd` wasn't
installed. Usage: `-File <path> [-Server <instance>]`.

### 5.3 Running it

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\run-pipeline.ps1
```

Expected: `[1/3] done` → `[2/3] done` → `[3/3] raw_orders=60 fact_rows=150
months_covered=11 mart_revenue=67948000`.

---

## 6. The .NET app — `app/TokoRetailApp/`

### 6.1 Project structure

```
app/TokoRetailApp/
├── Program.cs            — the ENTIRE API: Minimal API + Dapper (~200 lines)
├── appsettings.json      — connection string (config separated from code)
├── TokoRetailApp.csproj  — net8.0, Dapper 2.1.100, SqlClient 5.2.2 (pinned)
└── wwwroot/
    ├── index.html        — dashboard page (KPI cards, charts, write panel)
    ├── app.js            — fetch + Chart.js + refresh/glow logic
    └── style.css         — styling (incl. the KPI change-glow animation)
```

### 6.2 How it starts

`Program.cs` is a top-level-program Minimal API (no controllers, no Startup
class):

1. Reads the connection string `TokoRetail` from `appsettings.json` — it
   points at **`TokoRetailDW`** with `Trusted_Connection=True` (Windows auth,
   same SQL instance).
2. Maps the endpoints below.
3. `UseDefaultFiles()` + `UseStaticFiles()` serve `wwwroot/` — so
   http://localhost:5002 returns the dashboard and `/app.js` returns the
   script. One process serves API + frontend.

### 6.3 Read endpoints — the mart only

| Endpoint | SQL (essence) | Feeds |
|---|---|---|
| `GET /api/health` | none — returns `{status:"ok"}` | liveness |
| `GET /api/sales/summary` | `COUNT(DISTINCT order_id)`, `SUM(line_revenue)`, `SUM(qty)` from `mart.fact_sales` | 3 KPI cards |
| `GET /api/sales/monthly` | fact ⋈ `dim_date`, `GROUP BY year, month` | trend line chart |
| `GET /api/sales/top` | fact ⋈ `dim_product`, `TOP 5 ... ORDER BY Revenue DESC` | top-products bar |
| `GET /api/catalog` | customers + products **from the mart dims** | write-form dropdowns |

Every query is a plain `const string` SQL executed with **Dapper**
(`QueryAsync<T>` / `QueryFirstOrDefaultAsync<T>`), which maps result columns
straight into C# `record` DTOs (`SalesSummary`, `MonthlySales`, `TopProduct`,
…) by name. Dapper was chosen over EF Core deliberately: read-only analytics
needs zero ORM machinery — just SQL in, records out.

**The `dim keys = source ids` trick:** `GET /api/catalog` reads the dropdown
lists from `mart.dim_customer` / `mart.dim_product` (keeping the
"analytics reads only the mart" rule), but the dimension keys **are** the
source ids — so an id picked from a mart-backed dropdown is guaranteed valid
for writing back to OLTP.

### 6.4 Write endpoints — the source-system demo

| Endpoint | What it does in SQL |
|---|---|
| `POST /api/products/price` | `UPDATE [TokoRetail].dbo.products SET unit_price = @UnitPrice WHERE product_id = @ProductId` + returns `@@ROWCOUNT` (404 if 0 rows). Validates `unitPrice >= 0`. |
| `POST /api/orders` | One batch: `INSERT INTO [TokoRetail].dbo.orders (customer_id, order_date, status)` with `order_date = today`, `status = 'completed'`; `SCOPE_IDENTITY()` → header id; `INSERT INTO order_items (order_id, product_id, qty)`; returns both ids. Qty-only input — price is resolved from the catalog at transform time, exactly like the real schema. |
| `POST /api/pipeline/run` | The **real ELT**, same steps as `run-pipeline.ps1`: `BEGIN TRANSACTION` → `TRUNCATE` + cross-db `INSERT...SELECT` for all four tables → `COMMIT` → `EXEC mart.sp_RefreshMart` → returns per-stage counts (`RawOrders`, `RawOrderItems`, `FactRows`, `MartRevenue`, `MonthsCovered`) so the UI can *show* the flow. |

**Why cross-database SQL works:** the app connects to `TokoRetailDW`, but
both databases live on the **same SQL instance** with the same Windows
login, so `[TokoRetail].dbo.*` is reachable from the DW connection. This is
the same pattern `run-pipeline.ps1` uses — one connection, two databases.
(In production you'd use a dedicated ETL identity + linked server or ADF;
for a single-machine demo this is the simplest correct thing.)

### 6.5 Frontend (`wwwroot/`)

- **`index.html`** — header with a refresh toolbar (*Last updated* timestamp,
  auto-refresh checkbox + interval input 2–300 s, *Refresh now* button),
  3 KPI cards, trend line chart + top-products bar chart (Chart.js from CDN),
  and the **✍️ Write to Source (OLTP)** panel: an update-price box (product
  dropdown + price input), an add-order box (customer + product dropdowns +
  qty), a *▶ Run pipeline only* button, and a `#write-status` line.
- **`app.js`** — `refreshAll()` fetches the three read endpoints and redraws
  charts; a `setInterval` honours the auto-refresh input. After any write,
  `runPipelineAndRefresh()` calls `POST /api/pipeline/run`, then `refreshAll()`
  — and the KPI cards get a **change-glow** (CSS class toggled only when a
  displayed value actually changed), so the glow is *proof the numbers moved*.
  The status line narrates the flow:
  `✔ price Desk → US$ 500,000 → pipeline done: raw 60 orders · mart 150 rows · revenue US$ 69,348,000 · dashboard updated`.
- **`style.css`** — layout + the `.write-*` panel styles + the glow keyframes.

### 6.6 Running it

```powershell
cd C:\Users\ketya\tokoretail-project\app\TokoRetailApp
& "C:\Program Files\dotnet\dotnet.exe" run --no-launch-profile --urls http://localhost:5002
```

(`dotnet` may not be on PATH right after install — the full path always
works. `--no-launch-profile` avoids the template's random-port launch
settings; `--urls` pins the port.)

---

## 7. Azure artifacts — `azure/`

Written and validated, **not deployed** (no subscription used). Deploying is
one script + one SQL pass — see §10.

### 7.1 `main.bicep` — infrastructure as code

Deploys one resource group (`rg-tokoretail`) containing:

| Resource | Tier | Why |
|---|---|---|
| Azure SQL server + **two databases** (`TokoRetail` OLTP, `TokoRetailDW`) | DTU Basic | cheapest tier that works; mirrors the local two-database split exactly |
| Storage account (Blob, **Data Lake Gen2**, hierarchical namespace) | Standard | the raw landing zone for the cloud variant |
| Data Factory | v2 | orchestrates the ELT |

Parameters: `location` (default `southeastasia` — Singapore, closest to ID),
`prefix`, `sqlAdmin`, and `sqlAdminPassword` marked `@secure()` (never
logged). Everything is named `${prefix}-...` so deploys can't collide.

### 7.2 `deploy.ps1` — the one-command deploy

1. Checks the Azure CLI exists (`az`), else prints the install link.
2. `az login` if not signed in.
3. Prompts for a strong SQL password via `Read-Host -AsSecureString`
   (16+ chars, 3 of 4 categories) — never echoed.
4. `az deployment group create` with the Bicep template.
5. Prints the connection info you need for the SQL scripts and ADF.

### 7.3 `adf/` — the Data Factory pipeline (JSON, importable)

| File | What it is |
|---|---|
| `linked-services.json` | Two Azure SQL linked services: `ls_azure_sql_oltp` (→ `TokoRetail`) and `ls_azure_sql_dw` (→ `TokoRetailDW`). Server is a parameter; password is `REPLACE_ME` (production: managed identity). |
| `datasets.json` | Two **parameterized** table datasets: `ds_oltp_table` (any OLTP table) and `ds_raw_table` (any `raw.*` table). Parameterization is what lets one Copy activity serve all four tables. |
| `pl-elt.json` | The pipeline `pl_elt` — a step-for-step mirror of `run-pipeline.ps1`: ① `sp_reset_raw` (ExecuteProcedure → `raw.sp_ResetRaw`) → ② `copy_tables_to_raw` (ForEach over `@pipeline().parameters.tables`, batch 4, one Copy per table: OLTP → `raw.<table>`) → ③ `sp_refresh_mart` (ExecuteProcedure → `mart.sp_RefreshMart`). Dependencies chain ①→②→③. |
| `trg-daily-0200.json` | ScheduleTrigger — nightly at **02:00 Singapore time** (after business hours). |
| `README.md` | Import order: linked services → datasets → pipeline → trigger, then debug-run `pl_elt`. |

**The key architectural point:** the *transform* is the same T-SQL stored
procedure locally and in the cloud (`sp_RefreshMart`). ADF only orchestrates
reset → copy → transform. Change the business logic once, in SQL, and both
environments change. That's the ELT philosophy paying off.

---

## 8. Power BI — `powerbi/`

### 8.1 `tokoretail-sales.pbix` — the built report

- **Format:** PBIR (Power BI's new open report format), saved with Desktop
  2.160.
- **Connection:** SQL Server `localhost\SQLEXPRESS` → database
  `TokoRetailDW`, **Import mode**, Windows auth. Tables imported:
  `mart fact_sales`, `mart dim_date`, `mart dim_customer`, `mart dim_product`
  (Desktop prefixes schema names — note the space, not a dot).
- **Visuals on the page:**
  | Visual | Type | Fields |
  |---|---|---|
  | KPI cards | card | Orders 60 · Revenue 67,948,000 · Units 453 |
  | Top products | stacked bar | X = `mart dim_product.product_name`, Y = Total Revenue |
  | Monthly trend | line | X = `mart dim_date.month`, Y = Total Revenue |
- **Verified:** the cards show exactly the API's numbers (60 / 67,948,000 /
  453) — same mart, same truth, two consumers.

### 8.2 `measures.dax`

The measures to paste into Desktop (Modeling → New measure): `Total Revenue =
SUM(fact_sales[line_revenue])`, `Total Orders = DISTINCTCOUNT(order_id)`,
`Total Units = SUM(qty)`, plus derived KPIs (average order value, revenue per
unit). They exist so the report's numbers are *defined once* in DAX, not
hardcoded per visual.

### 8.3 `README.md` — the build guide

Step-by-step: connect → pick the four mart tables → add the visuals → add
measures → format → save. Written so the report can be rebuilt from scratch
in ~15 minutes.

### 8.4 Two lessons learned here

1. **Programmatic .pbix editing is a dead end.** Power BI Desktop 2.160
   rejects any externally rewritten pbix package (zip surgery invalidates
   the internal layout). The report had to be assembled in Desktop itself.
2. **Import mode needs a manual Refresh.** After a pipeline run, click
   **Refresh** in Desktop to see the change — which is itself the demo point:
   *one warehouse, many consumers, each refreshing on its own schedule.*

---

## 9. Complete file inventory

Every file in the project and what it means. (`bin/` and `obj/` under the app
are build artifacts — regenerated by `dotnet run`, never edited.)

### Root

| File | Meaning |
|---|---|
| `README.md` | Quick-start runbook: architecture diagram, skill-coverage table, run order, API endpoint table (reads + writes), Azure deploy steps |
| `PROJECT-REPORT.md` | This document — the deep from-scratch reference |

### `sql/` — databases & transform (run in numeric order)

| File | Meaning |
|---|---|
| `01-oltp-setup.sql` | Creates the **`TokoRetail`** source DB: 4 normalized tables (customers, products, orders, order_items) + seed data (12 / 15 / 60 / ~150). Re-runnable — drops & recreates. |
| `02-warehouse-setup.sql` | Creates **`TokoRetailDW`**: `raw` (faithful copies + `_loaded_at`), `stg` (typed/cleaned), `mart` (star: `dim_date`, `dim_customer`, `dim_product`, `fact_sales` with computed `line_revenue`). |
| `03-transform-proc.sql` | `mart.sp_RefreshMart` — the whole "T" of ELT: raw→stg cleaning, FK-safe rebuild order, dynamic `dim_date` range, fact rebuild at the declared grain. |
| `04-verify.sql` | Reconciliation: row counts raw vs source, revenue MATCH/MISMATCH, orphan check, consumer-view numbers. The pipeline's proof of correctness. |
| `05-adf-support.sql` | `raw.sp_ResetRaw` — truncate helper so ADF's Copy activities can reload raw idempotently. |

### `pipeline/` — local orchestration

| File | Meaning |
|---|---|
| `run-pipeline.ps1` | The local ELT: land OLTP→raw (in a transaction) → `EXEC mart.sp_RefreshMart` → print verification counts. The cloud pipeline mirrors this step for step. |
| `invoke-sqlfile.ps1` | sqlcmd substitute: runs a `.sql` file by splitting on `GO` batches (SSMS semantics), via the .NET SqlClient that ships with PowerShell. |

### `app/TokoRetailApp/` — the .NET 8 API + dashboard

| File | Meaning |
|---|---|
| `Program.cs` | The entire API: 5 read endpoints (mart only) + 3 write endpoints (OLTP + pipeline) + DTO records. See §6. |
| `appsettings.json` | Connection string `TokoRetail` → `TokoRetailDW`, Windows auth. Config separated from code. |
| `appsettings.Development.json` | Dev-only overrides (logging verbosity). |
| `TokoRetailApp.csproj` | net8.0; Dapper 2.1.100; **Microsoft.Data.SqlClient pinned to 5.2.2** (8.x is broken on net8.0 — see §12). |
| `Properties/launchSettings.json` | Template launch profiles (bypassed with `--no-launch-profile`). |
| `wwwroot/index.html` | Dashboard page: refresh toolbar, KPI cards, two charts, ✍️ Write to Source panel. |
| `wwwroot/app.js` | Fetch + Chart.js rendering, auto-refresh interval, KPI change-glow, write→pipeline→refresh chain. |
| `wwwroot/style.css` | Layout, panel styles, glow keyframes. |

### `azure/` — cloud artifacts (deploy-ready, not deployed)

| File | Meaning |
|---|---|
| `main.bicep` | IaC: resource group, Azure SQL server + 2 DBs (DTU Basic), Data Lake Gen2 storage, Data Factory. `southeastasia`. |
| `deploy.ps1` | One-command deploy: az login → secure password prompt → `az deployment group create` → prints connection info. |
| `adf/linked-services.json` | `ls_azure_sql_oltp` + `ls_azure_sql_dw` (server parameterized, password `REPLACE_ME`). |
| `adf/datasets.json` | Parameterized `ds_oltp_table` / `ds_raw_table` — one Copy activity serves all 4 tables. |
| `adf/pl-elt.json` | Pipeline `pl_elt`: `sp_reset_raw` → ForEach copies → `sp_refresh_mart`, chained by dependencies. |
| `adf/trg-daily-0200.json` | Nightly ScheduleTrigger, 02:00 Singapore time. |
| `adf/README.md` | Import order + debug-run instructions. |

### `powerbi/`

| File | Meaning |
|---|---|
| `tokoretail-sales.pbix` | The built report (PBIR, Desktop 2.160): KPI cards + top-products bar + monthly trend, same mart as the API. |
| `measures.dax` | DAX measures (Total Revenue / Orders / Units + derived) to paste into Desktop. |
| `README.md` | Build guide — rebuild the report from scratch in ~15 min. |

---

## 10. From-scratch runbook

Exact commands, in order, on a machine with SQL Server 2022 Express +
.NET 8 SDK installed (instance `localhost\SQLEXPRESS`, Windows auth).

```powershell
# ── 1. Build the databases (01 → 02 → 03 → 05) ─────────────────────────
cd C:\Users\ketya\tokoretail-project\pipeline
powershell -NoProfile -ExecutionPolicy Bypass -File .\invoke-sqlfile.ps1 -File ..\sql\01-oltp-setup.sql
powershell -NoProfile -ExecutionPolicy Bypass -File .\invoke-sqlfile.ps1 -File ..\sql\02-warehouse-setup.sql
powershell -NoProfile -ExecutionPolicy Bypass -File .\invoke-sqlfile.ps1 -File ..\sql\03-transform-proc.sql
powershell -NoProfile -ExecutionPolicy Bypass -File .\invoke-sqlfile.ps1 -File ..\sql\05-adf-support.sql

# ── 2. Run the pipeline (land + transform + verify) ────────────────────
powershell -NoProfile -ExecutionPolicy Bypass -File .\run-pipeline.ps1
# expect: raw_orders=60 fact_rows=150 months_covered=11 mart_revenue=67948000

# ── 3. Prove correctness ────────────────────────────────────────────────
powershell -NoProfile -ExecutionPolicy Bypass -File .\invoke-sqlfile.ps1 -File ..\sql\04-verify.sql
# expect: all counts match, verdict MATCH, 0 orphans

# ── 4. Start the app ────────────────────────────────────────────────────
cd ..\app\TokoRetailApp
& "C:\Program Files\dotnet\dotnet.exe" run --no-launch-profile --urls http://localhost:5002

# ── 5. Use it ───────────────────────────────────────────────────────────
# Browser: http://localhost:5002  (hard-refresh with Ctrl+F5 after changes)
# ✍️ Write to Source: change a price or add an order → pipeline runs
# automatically → KPI cards glow with the new real numbers.

# ── 6. Power BI (optional) ──────────────────────────────────────────────
# Open powerbi\tokoretail-sales.pbix in Desktop; Refresh to see pipeline
# changes. Rebuild from scratch via powerbi\README.md + measures.dax.

# ── 7. Azure (optional, needs a free account) ───────────────────────────
# cd azure ; .\deploy.ps1   → then run sql\01–03 + 05 against Azure SQL,
# import azure\adf\* into Data Factory (adf\README.md), debug-run pl_elt.
```

---

## 11. Verified numbers & test results

Everything below was actually executed and observed — these are the numbers
to quote in an interview.

### Baseline (seed data)

| Metric | Value |
|---|---|
| OLTP rows | 12 customers · 15 products · 60 orders · 150 order_items |
| Mart fact rows | 150 (grain: one per order line) |
| Revenue | **US$ 67,948,000** |
| Units | **453** |
| Months covered | 11 (2026; no February in the seed spread) |
| Top product | Desk — 12,600,000 (28 units @ 450,000) |
| Runners-up | Webcam 11,550,000 · Bookshelf 8,960,000 · Headset 8,400,000 · Chair 7,250,000 |

### Reconciliation (`04-verify.sql`)

- Row counts raw vs OLTP: 12/12, 15/15, 60/60, 150/150 ✓
- Source revenue vs mart revenue: 67,948,000 = 67,948,000 → **MATCH** ✓
- Orphan fact rows: **0** ✓

### End-to-end write-path test (the demo, executed via the API)

| Step | Action | Observed result |
|---|---|---|
| 1 | `GET /api/catalog` | 12 customers, 15 products; Desk id=5, price 450,000 |
| 2 | `POST /api/pipeline/run` (baseline) | raw 60/150, fact 150, revenue 67,948,000 |
| 3 | `POST /api/products/price` Desk → 500,000 + pipeline | revenue **69,348,000** — exactly +28 × 50,000 ✓ |
| 4 | `POST /api/orders` (customer 1, Desk ×2) + pipeline | **61 orders / 70,348,000 / 455 units** ✓ |
| 5 | Restore (price back, test order deleted) + pipeline | back to **60 / 67,948,000 / 453**; `04-verify.sql` still MATCH ✓ |

### Consumer consistency

The API summary, the web dashboard, and the Power BI cards all show
**60 / 67,948,000 / 453** from the same mart — the single-source-of-truth
claim, demonstrated.

---

## 12. Gotchas & lessons learned

Real problems hit during the build — each one is an interview story.

1. **`Microsoft.Data.SqlClient` 8.x is broken on .NET 8.** It ships no
   net8.0 assets, and its netstandard2.0 shim throws
   `PlatformNotSupportedException`. Fix: pin **5.2.2**. Lesson: newest ≠
   correct; read the package's asset list.
2. **`CREATE SCHEMA` / `CREATE VIEW` / `CREATE PROCEDURE` must be alone in
   their `GO` batch** — T-SQL parser requirement. Mixing them with other
   statements in one batch is a silent syntax error.
3. **PowerShell 5.1 reads BOM-less `.ps1` files as ANSI.** Any non-ASCII
   character (—, ✓, é) corrupts the script. Fix: keep scripts pure ASCII.
4. **Execution policy blocks `.ps1` by default.** Use
   `powershell -NoProfile -ExecutionPolicy Bypass -File ...` (or set
   `RemoteSigned` for yourself).
5. **`TRUNCATE` fails on tables referenced by foreign keys.** The mart
   rebuild must `DELETE FROM mart.fact_sales` first (children), then the
   dimensions — order matters.
6. **`dotnet` may not be on PATH** immediately after install — use the full
   path `"C:\Program Files\dotnet\dotnet.exe"`.
7. **`sqlcmd` wasn't installed** — rather than adding a dependency, the
   project ships `invoke-sqlfile.ps1` (split on `GO`, run batches, like
   SSMS). Lesson: a 40-line script beats a broken prerequisite.
8. **Programmatic `.pbix` editing is a dead end.** Desktop 2.160 rejects
   externally rewritten pbix packages (PBIR format). Reports must be
   assembled in Desktop itself.
9. **Import-mode Power BI needs a manual Refresh** after pipeline runs —
   turn the limitation into the demo point (one warehouse, many consumers,
   independent refresh schedules).
10. **`dim_date` must cover future dates.** The proc builds the calendar
    dynamically from Jan 1 of the earliest order year to Dec 31 of the
    latest — so a new order dated *today* is always FK-safe without
    touching the dimension.
11. **Declared grain saves projects.** `fact_sales` = one row per order
    line, decided before any DDL. Every consumer aggregates *up* from that
    grain; ambiguity here would make every downstream number debatable.
12. **Cross-database SQL on one instance is a legitimate pattern** — the
    app (connected to the DW) writes OLTP via `[TokoRetail].dbo.*`. Same
    instance + same Windows login = it just works. Know its limits (no
    cross-instance, no cross-server without linked servers).

---

*End of report. Questions? The code is the answer — every section above
links to a real file you can open, run, and change.*