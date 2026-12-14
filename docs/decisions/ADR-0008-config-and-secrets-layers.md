# ADR-0008: Config layers end in environment variables; secrets never in git

**Status:** Accepted · **Date:** 2026-12-14

## Context

The same code must run in dev, UAT, and (later) prod — with different
connection strings and credentials in each. Secrets committed to git are
secrets leaked (git history is forever). Yet the project must stay
runnable by anyone, anywhere, with zero setup friction in dev.

## Decision

A strict precedence chain, weakest to strongest:

1. **`appsettings.json`** — dev defaults (local SQL, Windows auth). No
   secrets. Committed.
2. **`appsettings.{Environment}.json`** — per-environment overrides
   (`appsettings.Uat.json` → UAT databases). Committed; still no secrets.
3. **Environment variables** — the prod pattern. `ConnectionStrings__*`,
   `Pipeline__OltpDatabase`, etc. Never committed; injected by the host
   (App Service settings, Key Vault references, CI secrets).

Around the chain:

- **ADF artifacts** keep `REPLACE_ME` placeholders in linked services; the
  READMEs point to Key Vault + managed identity for real deployments.
- **Bicep** takes the SQL admin password as a parameter prompted via
  `Read-Host -AsSecureString` — never a literal in the file.
- **Prod auth pattern:** least-privilege SQL login `tokoretail_app`
  (EXECUTE-only, ADR-0005); managed identity for ADF → Azure SQL.
- The OLTP database name is config (`Pipeline:OltpDatabase`), validated
  against `^[A-Za-z0-9_]+$` before it is ever interpolated into SQL.

## Consequences

- **Zero secrets in the repository** — verifiable with one `git log -p`
  search; the CI secret-scan (Phase 6) enforces it going forward.
- **Dev stays friction-free** — clone, run scripts, run app. No setup.
- **Prod is a config change, not a code change** — same binary, different
  environment variables.
- **Cost:** three layers to keep straight (documented in
  `docs\ENVIRONMENTS.md`); devs must remember env vars win over JSON.