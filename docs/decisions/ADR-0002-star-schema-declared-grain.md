# ADR-0002: Star schema with a declared fact grain

**Status:** Accepted · **Date:** 2026-12-14

## Context

Consumers (the .NET API, Power BI) need fast, explainable answers: revenue,
orders, units, by month / product / customer. Two ways to serve them:
one wide denormalized table, or a dimensional model. Whichever is chosen,
the fact table's **grain** (what one row means) must be declared — most
warehouse bugs are grain violations in disguise.

## Decision

**Kimball star schema** in `mart`:

- `dim_date` (one row per day, `date_key` = YYYYMMDD)
- `dim_customer` (one row per customer)
- `dim_product` (one row per product)
- `fact_sales` — **grain: one row per order line** (`order_line_id` PK),
  with FKs to all three dimensions and `line_revenue` as a *computed*
  column (`qty * unit_price`) so revenue can never drift from its inputs.

`order_id` is kept on the fact so orders are measured with
`COUNT(DISTINCT order_id)` — the standard pattern for "orders" from a
line-grain fact.

## Consequences

- **One grain, no ambiguity.** One order may legitimately buy the same
  product on two lines; `(order_id, product_id)` is *not* unique and the
  model says so. Quality test 9 enforces the declared grain.
- **Computed revenue** removes a whole class of inconsistency bugs.
- **Surrogate keys deferred:** dimension keys equal natural keys locally.
  Production would use IDENTITY + SCD Type 2 (documented, not built —
  scale does not justify it here).
- **Cost:** consumers must aggregate *up* from the grain; a wrong
  `SUM(qty)`-style shortcut (e.g. joining fact to fact) is possible — the
  data dictionary and the gate are the guardrails.