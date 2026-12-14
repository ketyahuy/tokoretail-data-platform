# ADR-0005: Writes go through stored procedures only

**Status:** Accepted · **Date:** 2026-12-14

## Context

The dashboard includes a source-system write demo (update a product price,
add an order) so the full flow — *change the source, watch the pipeline
propagate it* — is visible. That means the app writes to the OLTP database.
Naive approaches (building INSERT/UPDATE strings in C#) risk SQL injection
and scatter validation rules across the codebase.

## Decision

All writes go through **two stored procedures** (`sql\06-write-procs.sql`):

- `sp_UpdateProductPrice @ProductId, @NewPrice` — validates the product
  exists and the price is sane, then UPDATEs `dbo.products`.
- `sp_AddOrder @CustomerId, @OrderDate, @ProductId, @Qty` — validates
  customer/product/qty, inserts the order header + line in one transaction.

The API is a **thin door**: it passes parameters to `EXEC` and nothing else.
Validation lives in the database. The production login (`07-security.sql`)
gets `EXECUTE` on these procs and **no table-level DML anywhere**.

## Consequences

- **Injection-proof by construction** — parameters are bound, never
  concatenated; the only dynamic SQL in the project (database-name
  interpolation) is validated against `^[A-Za-z0-9_]+$` first.
- **Validation is testable without the app** — run the procs in SSMS.
- **One door to audit** — every write is a proc call; adding a new write
  operation requires a new proc (intentional friction, reviewed in code).
- **The database enforces its own rules** — the real-company pattern: even
  a buggy client cannot corrupt data the procs protect.
- **Cost:** two more objects to maintain; the proc bodies must be kept in
  sync with schema changes (the BUILD guides say so).