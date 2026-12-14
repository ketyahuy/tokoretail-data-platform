# ADR-0003: Truncate-load for idempotent runs

**Status:** Accepted · **Date:** 2026-12-14

## Context

The pipeline must answer: *what happens when it runs twice?* Options:

- **Incremental** — load only changes (watermark on `_loaded_at`, MERGE).
  Efficient, but needs watermark bookkeeping, delete handling, and careful
  ordering. Complexity that pays off only at scale.
- **Full truncate-load** — TRUNCATE the target, re-insert everything, inside
  one transaction.

Data volume here is tiny (hundreds of rows); the source of truth is a single
OLTP database on one instance.

## Decision

**Truncate-load.** Every run: `TRUNCATE` + `INSERT...SELECT` from OLTP into
each `raw` table **inside one transaction** (all-or-nothing), then
`sp_RefreshMart` rebuilds `stg` and `mart` completely.

## Consequences

- **Idempotent by construction.** Running the pipeline 100 times yields the
  same state as running it once. No duplicate rows, no partial loads — a
  failed run rolls back and leaves `raw` untouched.
- **Reprocessing is trivial.** "Rebuild everything" is just… running the
  pipeline. Recovery from a transform bug is one command (RUNBOOK §6.2).
- **Auditable.** `_loaded_at` on every raw row records when each load
  happened.
- **Cost:** O(source size) per run — irrelevant at this volume. **At
  production scale** the documented evolution is watermark-based
  incremental loads on `_loaded_at` (guide ch. 14); the schema already
  carries the column, so the migration path is real, not theoretical.