# Security Model

How this platform protects data — the same principles real companies apply,
scaled to a local machine. Three rules drive everything:

1. **Least privilege** — every identity gets only the permissions it needs.
2. **Secrets never live in code** — passwords come from config layers or a
   secret store, never from committed files.
3. **The database enforces its own rules** — validation lives in stored
   procedures, not scattered through the API.

## Authentication: dev vs production

| | DEV (this machine) | PROD pattern |
|---|---|---|
| App → SQL | Windows auth (`Trusted_Connection=True`) | SQL login `tokoretail_app` |
| Why | Zero friction, no password to manage | Service accounts can't use your Windows identity |
| Created by | — | `sql\07-security.sql` |

Dev keeps Windows auth on purpose. The production login is **already created**
by `07-security.sql`, so switching is a connection-string change, not a
redesign. (On this laptop SQL auth is Windows-only — LoginMode 1 — so the
login exists but is unused until Mixed Mode is enabled. That is itself the
more secure default.)

## Least-privilege matrix (`tokoretail_app`)

| Target | Permission | Why |
|---|---|---|
| `TokoRetailDW` → `mart` schema | `SELECT` + `EXECUTE` | Dashboard reads the star schema; pipeline runs `sp_RefreshMart` |
| `TokoRetailDW` → `raw` schema | `SELECT` + `INSERT` + `ALTER` | The ELT landing step loads and truncates raw tables |
| `TokoRetail` (OLTP) → `dbo` tables | `SELECT` only | The landing step reads the source; **no DML on tables at all** |
| `TokoRetail` → `sp_UpdateProductPrice`, `sp_AddOrder` | `EXECUTE` only | Writes go through the procedures below |

What it **cannot** do: insert/update/delete any OLTP table directly, read or
write `stg`, or touch anything outside these two databases. A leaked app
credential is a small blast radius — that is the point.

## Write path: stored procedures only

The app never runs `UPDATE`/`INSERT` against OLTP tables. It calls:

- `sp_UpdateProductPrice @ProductId, @UnitPrice` — validates input, updates,
  returns rows updated (0 → the API answers HTTP 404).
- `sp_AddOrder @CustomerId, @ProductId, @Qty` — validates input, checks the
  customer/product exist, inserts header + line item **in one transaction**.

Created by `sql\06-write-procs.sql` (`CREATE OR ALTER`, safe to re-run).
Benefits an interviewer will recognize: one place for business rules, atomic
multi-table writes, and `GRANT EXECUTE` instead of table permissions.

## Secrets handling

| Where | Pattern used here |
|---|---|
| App config | `appsettings.json` (dev, no secrets) → `appsettings.Uat.json` → **environment variables win** (`ConnectionStrings__TokoRetail`, …). Prod injects env vars from a secret store; nothing sensitive is committed. |
| `07-security.sql` | Password is a **placeholder** (`ChangeMe!2026#Local`). Real deployments replace it with a Key Vault reference at deploy time. |
| ADF linked services | `REPLACE_ME` placeholder; production uses `@Microsoft.KeyVault(SecretUri=...)` or a **managed identity** (no password at all). |
| Bicep / deploy.ps1 | SQL admin password is a **parameter**, prompted with `Read-Host -AsSecureString` — never hardcoded. |
| Git | `.gitignore` excludes `backups\` (database dumps can contain everything). |

## ADF (Azure path)

The pipeline in `azure\adf\` connects with the linked services above. The
production upgrade is a **managed identity**: ADF authenticates as itself, you
`CREATE USER ... FROM LOGIN` it in Azure SQL and grant the same minimal
permissions as `tokoretail_app` — no password to rotate, no secret to leak.

## Interview sound-bite

> "Dev runs on Windows auth for zero friction, but the production login is
> already built: a least-privilege SQL account that can only SELECT the OLTP
> source, SELECT/INSERT raw, and EXECUTE two stored procedures for writes —
> no table-level DML. Secrets never touch git: config layers end in environment
> variables, and the Azure artifacts use Key Vault references or managed
> identity. Validation lives in the database, so the API is a thin door."