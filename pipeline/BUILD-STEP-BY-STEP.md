# Pipeline — Run the ELT from scratch (every step)

> Rebuilds the full local data flow: **TokoRetail (OLTP) → raw → stg → mart**.
> ~1 minute. Assumes the SQL scripts 01–03 were already run
> (see `..\sql\BUILD-STEP-BY-STEP.md`).
> This is the local twin of the Azure Data Factory pipeline in `..\azure\adf\`.

---

## 0. Before you start

1. SQL Server `localhost\SQLEXPRESS` is running.
2. `TokoRetail` and `TokoRetailDW` exist (scripts 01–03 run).
3. Open PowerShell in the `pipeline` folder:

   ```powershell
   cd C:\Users\ketya\tokoretail-project\pipeline
   ```

---

## 1. Understand what the pipeline does

```
TokoRetail.dbo.*  ──(1) EXTRACT + LAND──►  TokoRetailDW.raw.*
   (cross-database INSERT...SELECT,          (truncate-load inside a
    inside one transaction)                   transaction = idempotent)
                       │
                       ▼
        (2) TRANSFORM:  EXEC mart.sp_RefreshMart
            raw ──► stg (typed, cleaned) ──► mart (star: dim_date,
            dim_customer, dim_product, fact_sales)
                       │
                       ▼
        (3) VERIFY:  row counts, months covered, mart revenue
```

Key design points (say these in an interview):

- **Truncate-load** makes every run **idempotent** — rerunning never duplicates rows.
- The transaction makes the land step **all-or-nothing** — a failure leaves raw untouched.
- All transformation logic lives in **one version-controlled stored procedure**,
  not in scattered tool clicks.
- **Every run is audited** in `ops.pipeline_runs` (`..\sql\08-ops-audit.sql`) —
  the dashboard's *Pipeline monitor* panel and `/api/health` read the same table.

---

## 2. Run it

```powershell
.\run-pipeline.ps1
```

Expected output:

```
=== TOKORETAIL ELT PIPELINE ===
Server: localhost\SQLEXPRESS  |  Source: TokoRetail  ->  Warehouse: TokoRetailDW  |  Env: DEV

[0/3] Audit: run #3 recorded (RUNNING) ....... ok
[1/3] Extract + land into raw ......... done
[2/3] Transform into stg + mart ....... done
[3/3] Verify:

raw_orders fact_rows months_covered mart_revenue
---------- --------- -------------- -------------
        60       150             11  67948000.00

Audit: run #3 closed as SUCCESS.
Pipeline complete. The mart is ready for Power BI and the web app.
```

(11 months because the sample data has no February 2026 orders. The `[0/3]`
audit line appears only if `..\sql\08-ops-audit.sql` was run — otherwise you
get a yellow *Audit: SKIPPED* hint and the pipeline still runs.)

Other options:

```powershell
.\run-pipeline.ps1 -Server ".\SQLEXPRESS"     # different instance name
.\run-pipeline.ps1 -OltpDb TokoRetail -WhDb TokoRetailDW   # explicit (defaults)
```

---

## 3. Prove it with the verification script

```powershell
.\invoke-sqlfile.ps1 -File ..\sql\04-verify.sql
```

Expected: row counts match the source, revenue verdict **MATCH ✓**
(67,948,000 on both sides), **0** orphan rows, and the three consumer
queries return **60 / 67,948,000 / 453**.

---

## 4. Gate it — the quality tests

Verification (section 3) is for humans. The **gate** is for machines — and
for your peace of mind before promoting anything:

```powershell
.\test-all.ps1
```

What it does: runs `..\sql\09-quality-tests.sql` (**11 automated checks** —
row counts vs source, revenue/units reconciliation, orphan keys, NULLs,
duplicate order lines, value sanity, mart not empty), prints the full
PASS/FAIL report, then checks the app's `/api/health` (soft — the dashboard
may simply be off).

**Exit code 0 = PASS, 1 = FAIL.** This exit code is what CI/CD and promotion
scripts check — *no green gate, no promotion*. It is not theoretical:
`.github\workflows\ci.yml` runs this same gate on every push, against a
throwaway SQL Server container (section 8 explains the other CI gate).

UAT: `.\test-all.ps1 -WhDb TokoRetailDW_UAT -OltpDb TokoRetail_UAT`
(database names are substituted into temp copies; the checked-in SQL files
stay DEV-default).

---

## 5. Re-run it any time (it is safe)

- The pipeline is idempotent — run it as often as you like.
- The web app calls it automatically after every write (price change or new
  order) via `POST /api/pipeline/run`.
- Manual example: change the **Desk** price to 500,000 in the dashboard, then
  run `.\run-pipeline.ps1` → mart revenue becomes **69,348,000**
  (28 Desk units × +50,000). This proves one OLTP change flowed end-to-end.

---

## 6. Do it manually in SSMS (to understand the script)

The script is only two SQL statements — you can run them yourself:

**Step 1 — land** (repeat the pattern for each of the 4 tables):

```sql
BEGIN TRANSACTION;
TRUNCATE TABLE raw.customers;
INSERT INTO raw.customers (customer_id, name, city, email, signup_date, segment)
SELECT customer_id, name, city, email, signup_date, segment
FROM [TokoRetail].dbo.customers;
-- ... products, orders, order_items the same way ...
COMMIT TRANSACTION;
```

**Step 2 — transform:**

```sql
EXEC mart.sp_RefreshMart;
```

**Step 3 — verify:** run `..\sql\04-verify.sql`.

---

## 7. Safety net: backup & restore

Before risky changes (schema edits, data experiments), take a snapshot:

```powershell
.\backup-db.ps1 -Database TokoRetail
.\backup-db.ps1 -Database TokoRetailDW
```

What it does: `BACKUP DATABASE ... WITH INIT, CHECKSUM` into `..\backups\`
(gitignored), keeping the **5 newest** backups per database.

To go back to a snapshot:

```powershell
.\restore-db.ps1 -Database TokoRetail
```

It shows the backup's timestamp first and asks you to type **YES** — read
the date, then confirm. After restoring, re-run the pipeline so the mart
matches the restored source. (Full incident playbook: `..\docs\RUNBOOK.md`.)

---

## 8. Secret scan — keep secrets out of git

Git is forever: once a password is committed, treat it as leaked. This
scanner is the machine check that stops that — and it is **CI gate 1**
(`.github\workflows\ci.yml`), running on every push before anything else:

```powershell
.\check-secrets.ps1
```

What it does: scans every file that could end up in a commit (git-tracked +
untracked; gitignored files like `backups\` are skipped) for secret-looking
patterns — connection-string passwords, storage account keys / SAS tokens,
GitHub / AWS / OpenAI key formats, private-key blocks.

**Exit code 0 = CLEAN, 1 = findings** (file:line + masked value for each).
Exactly like the quality gate, CI propagates that exit code — a finding
fails the build.

Documented placeholders are whitelisted (`REPLACE_ME`, the local login in
`..\sql\07-security.sql`, the throwaway CI container password). The
whitelist lives at the top of the script — extending it is a deliberate,
reviewable change; never weaken the patterns themselves.

**Local habit:** run it before every commit.

---

## Troubleshooting

| Problem | Fix |
| --- | --- |
| *A network-related or instance-specific error* | Pass the right instance: `.\run-pipeline.ps1 -Server ".\SQLEXPRESS"`. |
| *Could not find stored procedure 'mart.sp_RefreshMart'* | Run `..\sql\03-transform-proc.sql` first. |
| *Cannot open database "TokoRetailDW"* | Run `..\sql\02-warehouse-setup.sql` first. |
| PowerShell blocks the script | `powershell -NoProfile -ExecutionPolicy Bypass -File .\run-pipeline.ps1`. |
| *Audit: SKIPPED* warning | Run `..\sql\08-ops-audit.sql` once to create the audit table; the pipeline works without it, but nothing is recorded. |
| Numbers look stale | You changed data but did not re-run — run the pipeline again (or use the app, which does it for you). |
| Secret scan flags a line that is safe | If it is a documented placeholder, add it to `$allowedExact` in `check-secrets.ps1` (a reviewable change) — do not weaken the patterns. |
