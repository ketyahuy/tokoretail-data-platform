# 🎯 Interview Cheat Sheet — TokoRetail Data Platform (one page)

> Repo: https://github.com/ketyahuy/tokoretail-data-platform · Full practice
> script: `docs/DEMO-REHEARSAL.md` · Incidents: `docs/RUNBOOK.md`

## The pitch (30 seconds)

> "A working data platform, not slides: retail OLTP → ELT pipeline → star
> schema warehouse → .NET API + dashboard + Power BI. An 11-check quality
> gate must pass before anything is promoted from dev to UAT, and every push
> to GitHub runs three automated gates. I can show you a real write — change
> a price in the source, the whole flow updates, with an audit row proving it."

## Architecture (say it in five lines)

```
OLTP (4 tables) → ELT (run-pipeline.ps1 / ADF pl-elt, audited)
  → raw → stg → mart (star: dim_date, dim_customer, dim_product, fact_sales)
  → API + dashboard (:5002) · Power BI · quality gate (11 checks)
```

## Numbers (memorise)

| | |
|---|---|
| **60 / 67,948,000 / 453** | orders / revenue US$ / units — baseline everywhere |
| **150** | fact rows — grain: one row per order line |
| **12 / 15 / 11** | customers / products / months of history |
| **Desk: 12,600,000 · 28 @ 450,000** | top product — the write-demo product |
| **11 / 3 / 8** | quality checks / CI gates / ADRs |

## Why X, not Y (one line each)

| Choice | Why |
|---|---|
| **ELT not ETL** | Transform lives in version-controlled SQL (`sp_RefreshMart`) — reviewable, testable, same code local + CI |
| **Truncate-load not incremental** | Idempotent, seconds at this scale; a mistake = fix source, re-run. Incremental is documented for production |
| **Stored-proc-only writes** | Least privilege, injection-resistant, every write goes through reviewed code |
| **Dev / UAT split** | UAT is frozen, built only by promotion (backup → restore → verify, logged) |
| **3 CI gates, cheap-first** | Secrets (10s) → data pipeline + gate (30s) → app build (50s); fail fast, fail obvious |
| **App reads mart, not OLTP** | Reports never compete with the system of record |
| **Fact grain = order line** | Every consumer aggregates up from the grain, never down — no double counting |

## The demo (five beats)

1. **Dashboard** — 60 / 67,948,000 / 453 + Pipeline Monitor SUCCESS rows
2. **Write** — Desk 450,000 → 500,000 ⇒ revenue **69,348,000** (28 × 50,000); revert ⇒ baseline returns exactly
3. **Gate** — `test-all.ps1` → 11/11 PASS, exit 0
4. **Promote** — `promote-to-uat.ps1` → UAT rebuilt + `promotions.log`
5. **GitHub** — badge green; tell the first-run story: *unquoted `localhost,1433` (PowerShell array operator) → missing `03-transform-proc.sql` → third run green, three times in a row*

## If asked about scale / production

> "Truncate-load stops being cheap at scale. The fix is documented, not
> hypothetical: incremental loads with watermarks, SCD2 dimensions, ADF
> orchestration, Azure SQL elasticity, Key Vault, managed identity — all
> mapped in `docs/AZURE-PRODUCTION.md` with Bicep + ADF artifacts ready."

## Emergency (one line each)

- **Dashboard dead** → SQL stopped: `services.msc` → start *SQL Server (SQLEXPRESS)*
- **App dead** → `dotnet run --no-launch-profile --urls http://localhost:5002` (from `app\TokoRetailApp`)
- **Numbers wrong** → click **Run pipeline only** — truncate-load recomputes everything
- **CI red** → `gh run view <id> --log-failed` — the gate tells you exactly which step

*Print this page. Practise the pitch until it is 30 seconds without notes.*