# ADR-0004: Dev/UAT environments with backup-restore promotion

**Status:** Accepted · **Date:** 2026-12-14

## Context

Real teams never develop directly against the environment stakeholders
accept. They need at least two: a place to break things (**dev**) and a
frozen copy for acceptance (**UAT**). This project runs on a single local
SQL Server Express instance — no separate servers — so the environment
boundary must be drawn with databases, not machines.

## Decision

- **DEV** = `TokoRetail` + `TokoRetailDW`. Free to break; this is where all
  development and testing happens.
- **UAT** = `TokoRetail_UAT` + `TokoRetailDW_UAT`. **Created only by
  promotion** (`pipeline\promote-to-uat.ps1`), never edited by hand, never
  developed in.
- **Promotion** = BACKUP dev → RESTORE as UAT (files moved to instance
  defaults) → verify (reconciliation, orphans, KPI equality) → append to
  `backups\promotions.log`. Retention: 5 newest backups per database.
- The app is environment-aware: `ASPNETCORE_ENVIRONMENT=UAT` +
  `appsettings.Uat.json` points it at the UAT databases; `/api/health`
  reports which environment it serves.

## Consequences

- **UAT is disposable and reproducible.** Broken or stale? Re-promote — one
  command, verified result, logged.
- **The promotion flow is the deployment rehearsal.** The same
  backup → restore → verify steps map to real prod deployments; only the
  plumbing (server, auth) changes.
- **Write isolation is testable:** writes made in dev never appear in UAT
  until the next promotion (verified during Phase 2 acceptance).
- **Cost:** UAT lags dev by design (it is a snapshot, not a live copy) —
  that is the point of a frozen acceptance environment.