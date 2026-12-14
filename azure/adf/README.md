# Azure Data Factory artifacts — import guide

These JSON files are the **cloud twin** of `pipeline/run-pipeline.ps1`:

| Local (PowerShell) | Azure (Data Factory) |
|---|---|
| truncate raw + cross-db INSERT | `sp_reset_raw` + ForEach **Copy** activities |
| `EXEC mart.sp_RefreshMart` | **ExecuteProcedure** activity `sp_refresh_mart` |
| manual / ad-hoc | **Schedule trigger** nightly 02:00 |

Pipeline shape:

```
sp_reset_raw ──► copy_tables_to_raw (ForEach: customers, products,
                 orders, order_items  ──► Copy OLTP table → raw.<table>)
                        │
                        ▼
                 sp_refresh_mart (raw → stg → mart, all in T-SQL)
```

## Files

| File | What it is |
|---|---|
| `linked-services.json` | 2 Azure SQL linked services (OLTP + DW). Replace `REPLACE_ME` with the SQL password. |
| `datasets.json` | Parameterized `AzureSqlTable` datasets (source table / raw table). |
| `pl-elt.json` | The ELT pipeline (ForEach + Copy + 2 stored procs). |
| `trg-daily-0200.json` | Nightly schedule trigger (02:00 Singapore). |

## Import into a deployed Data Factory

1. Deploy the infrastructure first: `..\deploy.ps1` (needs Azure CLI + subscription).
2. Portal → your **Data Factory** → **Launch studio** (Author & Monitor).
3. **Manage** tab → **Linked** → new linked service → open its **code view**
   (</> icon) → paste one object from `linked-services.json` → set the
   `server` parameter to the deployed SQL FQDN → replace `REPLACE_ME`. Repeat
   for the second one.
4. **Datasets** tab → same trick with `datasets.json` (two objects).
5. **Pipelines** → **+** → name it `pl_elt` → open the pipeline → switch to
   **code view** → paste `pl-elt.json` contents → **Save** → **Debug run**.
6. **Triggers** (in studio: Manage → Author → Trigger, or paste
   `trg-daily-0200.json` the same way) → attach to `pl_elt`.

> Also run `sql\05-adf-support.sql` on the warehouse DB first — it creates
> `raw.sp_ResetRaw`, which the pipeline's first activity calls.

## Production upgrades (say these in the interview)

- **Managed identity** instead of SQL passwords (grant the ADF system
  identity `db_datareader`/`db_datawriter` on the DW).
- **Parameterize per environment** (dev/prod) with ARM template parameters
  or Azure Key Vault references.
- **Alerting**: enable monitor triggers → send email/Teams on failure.
- **Incremental loads**: watermark column (`_loaded_at`) instead of full
  truncate-load, once data volume grows.