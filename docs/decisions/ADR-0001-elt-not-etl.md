# ADR-0001: ELT, not ETL

**Status:** Accepted · **Date:** 2026-12-14

## Context

The platform moves data from an OLTP source (`TokoRetail`) into a warehouse
(`TokoRetailDW`). Two classic patterns exist:

- **ETL** — extract, *transform in a separate engine*, then load clean data.
- **ELT** — extract, *land raw first*, then transform inside the warehouse
  with SQL.

ETL was the default when transform engines were expensive and warehouses
weak. Modern cloud warehouses (Azure SQL, Synapse, Fabric) have plenty of
compute, and the source of truth question matters more than engine cost.

## Decision

**ELT.** The pipeline lands faithful copies into `raw` (plus `_loaded_at`),
then `EXEC mart.sp_RefreshMart` transforms `raw → stg → mart` entirely in
T-SQL. All transformation logic lives in one version-controlled stored
procedure.

## Consequences

- **Raw is the source of truth for reprocessing.** A transform bug is fixed
  by editing the proc and rebuilding — the OLTP source is never re-queried
  needlessly, and no data is lost between "extracted" and "loaded".
- **Logic is reviewable.** One proc, in git, diffable — not scattered tool
  clicks or hidden in a pipeline UI.
- **Cost:** raw duplicates data (fine at this scale); full transforms each
  run (see ADR-0003 for why that is acceptable here).
- **Production path:** identical shape in Azure — ADF copies to ADLS/Azure
  SQL raw, T-SQL (or Spark) transforms. The decision survives the move.