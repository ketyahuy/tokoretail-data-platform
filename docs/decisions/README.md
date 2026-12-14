# Architecture Decision Records (ADRs)

> One file per decision. Format: **Status** (Accepted / Superseded),
> **Context** (the problem), **Decision** (what we chose), **Consequences**
> (what it costs and buys). Read top to bottom — they build on each other.
>
> Rule: a change that contradicts an accepted ADR must either supersede it
> (new ADR, old one marked *Superseded*) or not happen.

| # | Decision | Status |
|---|---|---|
| [0001](ADR-0001-elt-not-etl.md) | ELT, not ETL — land raw first, transform in the warehouse | Accepted |
| [0002](ADR-0002-star-schema-declared-grain.md) | Star schema with a declared fact grain | Accepted |
| [0003](ADR-0003-truncate-load-idempotent.md) | Truncate-load for idempotent runs | Accepted |
| [0004](ADR-0004-dev-uat-promotion.md) | Dev/UAT environments with backup-restore promotion | Accepted |
| [0005](ADR-0005-writes-via-stored-procedures.md) | Writes go through stored procedures only | Accepted |
| [0006](ADR-0006-quality-gate-exit-code.md) | Quality gate with a machine-readable exit code | Accepted |
| [0007](ADR-0007-pipeline-audit-table.md) | Every pipeline run is audited in the database | Accepted |
| [0008](ADR-0008-config-and-secrets-layers.md) | Config layers end in environment variables; secrets never in git | Accepted |