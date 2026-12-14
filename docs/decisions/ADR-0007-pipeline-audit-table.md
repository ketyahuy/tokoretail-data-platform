# ADR-0007: Every pipeline run is audited in the database

**Status:** Accepted · **Date:** 2026-12-14

## Context

The first question any operator asks is: *"when did the pipeline last run,
and did it succeed?"* Console logs and memory do not answer that. The
answer must be queryable, survive restarts, and be readable by both humans
(dashboard) and machines (health endpoint, later alerting).

## Decision

An audit table in the warehouse — `ops.pipeline_runs`
(`sql\08-ops-audit.sql`): one row per run with `started_at`,
`finished_at`, `status` (`RUNNING` → `SUCCESS` / `FAILED`), key counts
(`raw_orders`, `fact_rows`, `mart_revenue`) and `error_message` (≤ 400
chars). Plus `ops.vw_last_run` for quick "last run" reads.

**Both writers** record runs: `pipeline\run-pipeline.ps1` and the app's
`POST /api/pipeline/run`. The pattern: INSERT a RUNNING row at start, UPDATE
it to SUCCESS (with counts) or FAILED (with the error) at the end. A failed
batch can leave an open transaction, so the FAILED update uses a **fresh
connection**. Audit failures are **non-fatal** — the pipeline still runs if
the audit table is missing (it warns and suggests running `08`).

Readers: dashboard **Pipeline Monitor** panel (last 5 runs),
`GET /api/pipeline/status`, and `GET /api/health` (`lastRun`).

## Consequences

- **One source of truth for "is the flow alive"** — panel, endpoint, and
  SQL all read the same table.
- **FAILED rows keep their error** — incidents start from a stored message,
  not a screenshot (RUNBOOK §6.2).
- **Environment is recorded** (`DEV`/`UAT`, derived from the warehouse DB
  name) — audit rows never mix environments silently.
- **Cost:** two extra statements per run; the audit table must exist
  (`08`) or runs are unrecorded (the warn-and-continue design keeps this
  from ever breaking the pipeline).
- **Production path:** the same table feeds alerting (e.g. "no SUCCESS row
  in 26 hours → page someone").