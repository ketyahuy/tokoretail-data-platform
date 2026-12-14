# ADR-0006: Quality gate with a machine-readable exit code

**Status:** Accepted · **Date:** 2026-12-14

## Context

`04-verify.sql` reconciles the mart against the source — but a human has to
read its output. Before promoting dev → UAT (and later, before deploying to
prod), *something* must decide "is the data correct?" without eyeballs.
That something must also be runnable by CI.

## Decision

A two-part gate:

1. **`sql\09-quality-tests.sql`** — 11 automated checks, each returning
   PASS/FAIL with a detail string, plus a final verdict row:
   - 1–4 row counts: `raw` = OLTP source (customers / products / orders /
     order_items)
   - 5–6 revenue + units reconciliation: source = mart
   - 7 orphan keys (fact → dims = 0) · 8 no NULL keys/measures ·
     9 no duplicate order lines (the declared grain) · 10 value sanity
     (qty > 0, revenue ≥ 0) · 11 mart not empty
2. **`pipeline\test-all.ps1`** — runs the checks, prints the report, then
   checks the app's health (soft). **Exit 0 = PASS, exit 1 = FAIL.**

Order of operations is fixed: **pipeline → gate → promote.** The gate also
supports UAT (`-WhDb TokoRetailDW_UAT -OltpDb TokoRetail_UAT`) by
substituting database names into temporary SQL copies — checked-in files
stay DEV-default.

## Consequences

- **"No green gate, no promotion"** is a rule machines can enforce — the
  exit code is the contract CI/CD will check (Phase 6).
- **The gate earned its keep on day one:** it caught a wrong duplicate test
  during development (the fact grain is the order *line*; one order may buy
  the same product twice). The test was corrected to check `order_line_id`.
- **Cost:** 11 checks to maintain; when the schema or contracts change
  (DATA-DICTIONARY §4), the gate changes with them.