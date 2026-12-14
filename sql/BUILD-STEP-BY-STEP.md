# SQL — Build both databases from scratch (every step)

> Rebuilds the **TokoRetail** source database (OLTP) and the **TokoRetailDW**
> warehouse (raw → stg → mart star schema). ~5 minutes.
> Assumes: SQL Server 2022 Express installed, instance `localhost\SQLEXPRESS`.
> No `sqlcmd` needed — use `pipeline\invoke-sqlfile.ps1` (or SSMS / Azure Data Studio).

---

## 0. Before you start

1. Confirm SQL Server is running: press **Win+R**, type `services.msc`, find
   **SQL Server (SQLEXPRESS)** — Status must be *Running*. If stopped:
   right-click → **Start**.
2. Open PowerShell in the `pipeline` folder (the runner script lives there):

   ```powershell
   cd C:\Users\ketya\tokoretail-project\pipeline
   ```

---

## 1. Create the source database — `01-oltp-setup.sql`

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\01-oltp-setup.sql
```

What it does: drops and recreates `TokoRetail` with 4 tables and sample data —
**12 customers, 15 products, 60 orders** (across 2026), **~150 order lines**.

Expected last line:

```
OK: 01-oltp-setup.sql - <n> batch(es) executed.
```

> Safe to re-run at any time — it always rebuilds the same baseline data.

---

## 2. Create the warehouse — `02-warehouse-setup.sql`

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\02-warehouse-setup.sql
```

What it does: drops and recreates `TokoRetailDW` with three schemas:

| Schema | Role |
| --- | --- |
| `raw` | Faithful copies of the OLTP tables (+ `_loaded_at` stamp) |
| `stg` | Typed, cleaned staging |
| `mart` | Star schema: `dim_date`, `dim_customer`, `dim_product`, `fact_sales` |

It also creates `dim_date` covering the full years of the order dates.

---

## 3. Create the transform procedure — `03-transform-proc.sql`

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\03-transform-proc.sql
```

What it does: creates `mart.sp_RefreshMart` — the whole **"T" of ELT**. One
`EXEC` rebuilds `stg` + `mart` from `raw` (resolves prices from
`stg.products` at build time, so one OLTP price change re-prices every fact
row). Uses `CREATE OR ALTER`, so re-running is safe.

---

## 4. Create the ADF helper — `05-adf-support.sql` (optional locally)

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\05-adf-support.sql
```

What it does: creates `raw.sp_ResetRaw` (truncates the four raw tables so the
Azure Data Factory copy activities can reload idempotently). **Only needed for
the Azure path** — running it locally is harmless.

---

## 5. Write-path stored procedures — `06-write-procs.sql`

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\06-write-procs.sql
```

What it does: creates the two stored procedures the app calls **instead of
touching tables directly**:

| Procedure | Purpose |
| --- | --- |
| `sp_UpdateProductPrice` | Validates + updates `products.unit_price`, returns rows updated |
| `sp_AddOrder` | Validates + inserts an order header and its line item in ONE transaction |

Why: validation and referential checks live **in the database** — the API is a
thin door, and the production login gets `EXECUTE` only (next section). The
real-company pattern: the database enforces its own rules.

---

## 6. Least-privilege login — `07-security.sql`

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\07-security.sql
```

What it does: creates the SQL login `tokoretail_app` with the **minimal**
permissions a production app needs — `SELECT` on `mart`, `EXECUTE` on the two
write procs, no table-level DML anywhere. The password in the script is a
placeholder; real deployments inject it from a secret store (see
`docs\SECURITY.md`).

> Local dev keeps using Windows auth — this login exists so the production
> pattern is real and ready. On this machine SQL auth is Windows-only
> (LoginMode 1), so the login is created but unused until Mixed Mode is enabled.

---

## 7. Pipeline audit table — `08-ops-audit.sql`

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\08-ops-audit.sql
```

What it does: creates the `ops` schema + `ops.pipeline_runs` — one row per
pipeline run (start/finish time, `RUNNING` → `SUCCESS`/`FAILED`, key counts,
error message) — plus `ops.vw_last_run`, a quick "last run" view.

Why: monitoring. Real platforms answer *"when did the pipeline last run, and
did it succeed?"* from an audit table, not from memory. Both writers record
here: `pipeline\run-pipeline.ps1` and the dashboard's **Run pipeline** button.
The dashboard's *Pipeline monitor* panel and `/api/health` read the same table.

> One-time setup — run once after step 2 (or any time afterwards). Safe to re-run.

---

## 8. Load the data and verify

1. Run the pipeline (see `..\pipeline\BUILD-STEP-BY-STEP.md`):

   ```powershell
   .\run-pipeline.ps1
   ```

2. Run the verification script:

   ```powershell
   .\invoke-sqlfile.ps1 -File ..\sql\04-verify.sql
   ```

Expected results (the verified baseline):

| Check | Expected |
| --- | --- |
| Check 1 — row counts | `warehouse_rows` = `source_rows` for all 4 tables (12 / 15 / 60 / ~150) |
| Check 2 — revenue | `source_revenue` = `mart_revenue` = **67,948,000** → verdict `MATCH ✓` |
| Check 3 — orphan keys | `orphan_rows` = **0** |
| Summary query | **60** orders / **67,948,000** revenue / **453** units |

If all four pass, the databases are correct and ready for the app and Power BI.

---

## 9. Quality gate — `09-quality-tests.sql` + `test-all.ps1`

After every pipeline run, gate the data before anyone trusts it:

```powershell
.\test-all.ps1
```

What it does: runs `09-quality-tests.sql` — **11 automated checks** — and
prints a PASS/FAIL report plus a verdict:

| # | Check |
| --- | --- |
| 1–4 | Row counts: `raw` = OLTP source (customers / products / orders / order_items) |
| 5–6 | Revenue + units reconciliation: source = mart |
| 7 | Orphan keys: fact → dims must be 0 |
| 8 | No NULL keys or measures in `fact_sales` |
| 9 | No duplicate order lines (`order_line_id` — the fact grain) |
| 10 | Value sanity: qty > 0, revenue ≥ 0 |
| 11 | Mart not empty |

`test-all.ps1` also prints `04-verify.sql` for humans and checks the app's
`/api/health` (soft — the dashboard may simply be off). **Exit code 0 = PASS,
1 = FAIL**: a non-zero code means *do not promote, do not trust the mart*.

UAT: `.\test-all.ps1 -WhDb TokoRetailDW_UAT -OltpDb TokoRetail_UAT` — the
script substitutes the database names into temporary copies; the checked-in
SQL files stay DEV-default and untouched.

> The gate earned its keep on day one: during development it caught a wrong
> "duplicate rows" test — the fact grain is the order LINE, and one order may
> legitimately buy the same product on two lines. The test was corrected to
> check `order_line_id`, the real grain. That is what a quality gate is for.

---

## 10. Alternative: run the scripts in SSMS / Azure Data Studio

1. Open the script file (File → Open).
2. Connect to `localhost\SQLEXPRESS`, Windows authentication.
3. Click **Execute**. `GO` batch separators are handled automatically.

The PowerShell runner exists only because `sqlcmd` is not installed on this
machine — it splits each file on `GO` and executes batch-by-batch, exactly
like SSMS.

---

## 11. View data from the command line (sqlcmd)

`sqlcmd` (Microsoft.Sqlcmd) is installed. On this machine you must force
shared memory with the **`lpc:` prefix** — plain `localhost\SQLEXPRESS` tries
TCP first, which needs the SQL Browser service (stopped here):

```powershell
sqlcmd -S "lpc:localhost\SQLEXPRESS" -E -d TokoRetailDW -Q "SELECT TOP 10 * FROM mart.fact_sales;"
```

- `-E` = Windows authentication (no password)
- `-d TokoRetailDW` = database (use `TokoRetail` for the source tables)
- `-Q "..."` = run one query, print results, exit

**Interactive mode** — browse freely; end each query with `GO`, type `exit` to quit:

```powershell
sqlcmd -S "lpc:localhost\SQLEXPRESS" -E -d TokoRetailDW
```

Handy first queries:

```sql
-- KPI baseline (expect 60 / 67948000 / 453)
SELECT COUNT(DISTINCT order_id) AS Orders,
       SUM(line_revenue)        AS Revenue,
       SUM(qty)                 AS Units
FROM mart.fact_sales;

-- First 10 rows of the source tables
SELECT TOP 10 * FROM TokoRetail.dbo.orders;
SELECT TOP 10 * FROM TokoRetail.dbo.products;
```

> If you get a **timeout** error, your shell is still resolving the old ODBC
> sqlcmd — open a **new** terminal, or use the full path
> `C:\Program Files\SqlCmd\sqlcmd.exe`.

---

## Troubleshooting

| Problem | Fix |
| --- | --- |
| *A network-related or instance-specific error* | Wrong instance name. Try `-Server ".\SQLEXPRESS"` or check `services.msc`. |
| *Cannot open database "TokoRetailDW"* | Scripts must run in order: 01 → 02 → 03 (then 05 / 06 / 07 for the write path + security, 08 for the audit table; 09 is the quality gate — run it after the pipeline). |
| PowerShell blocks the script | Run via `powershell -NoProfile -ExecutionPolicy Bypass -File .\invoke-sqlfile.ps1 -File ..\sql\01-oltp-setup.sql`. |
| Want the original baseline back after experiments | Re-run 01 and 02 (they drop + recreate), then `run-pipeline.ps1`. |
