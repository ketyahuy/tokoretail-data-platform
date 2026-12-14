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

---

## 2. Run it

```powershell
.\run-pipeline.ps1
```

Expected output:

```
=== TOKORETAIL ELT PIPELINE ===
Server: localhost\SQLEXPRESS  |  Source: TokoRetail  ->  Warehouse: TokoRetailDW

[1/3] Extract + land into raw ......... done
[2/3] Transform into stg + mart ....... done
[3/3] Verify:

raw_orders  fact_rows  months_covered  mart_revenue
60          150        11              67948000

Pipeline complete. The mart is ready for Power BI and the web app.
```

(11 months because the sample data has no February 2026 orders.)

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

## 4. Re-run it any time (it is safe)

- The pipeline is idempotent — run it as often as you like.
- The web app calls it automatically after every write (price change or new
  order) via `POST /api/pipeline/run`.
- Manual example: change the **Desk** price to 500,000 in the dashboard, then
  run `.\run-pipeline.ps1` → mart revenue becomes **69,348,000**
  (28 Desk units × +50,000). This proves one OLTP change flowed end-to-end.

---

## 5. Do it manually in SSMS (to understand the script)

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

## Troubleshooting

| Problem | Fix |
| --- | --- |
| *A network-related or instance-specific error* | Pass the right instance: `.\run-pipeline.ps1 -Server ".\SQLEXPRESS"`. |
| *Could not find stored procedure 'mart.sp_RefreshMart'* | Run `..\sql\03-transform-proc.sql` first. |
| *Cannot open database "TokoRetailDW"* | Run `..\sql\02-warehouse-setup.sql` first. |
| PowerShell blocks the script | `powershell -NoProfile -ExecutionPolicy Bypass -File .\run-pipeline.ps1`. |
| Numbers look stale | You changed data but did not re-run — run the pipeline again (or use the app, which does it for you). |
