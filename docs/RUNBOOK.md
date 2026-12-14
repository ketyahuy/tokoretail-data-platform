# RUNBOOK — Operating the TokoRetail Data Platform

> The "what do I do when…" document. Written for whoever is on call —
> today that is you, tomorrow it is a teammate. Every procedure below was
> tested on this machine; commands assume PowerShell opened in
> `C:\Users\ketya\tokoretail-project\pipeline`.

---

## 1. System overview

| Component | What it is | Where |
|---|---|---|
| SQL Server 2022 Express | The database engine (instance `localhost\SQLEXPRESS`) | Windows service `MSSQL$SQLEXPRESS` |
| `TokoRetail` | OLTP source database (customers, products, orders, order_items) | SQL Server |
| `TokoRetailDW` | Warehouse: `raw` → `stg` → `mart` star schema + `ops` audit | SQL Server |
| `TokoRetail_UAT` / `TokoRetailDW_UAT` | Frozen acceptance copies (only `promote-to-uat.ps1` writes them) | SQL Server |
| `pipeline\run-pipeline.ps1` | The ELT: land → transform → verify, audited | `pipeline\` |
| `pipeline\test-all.ps1` | Quality gate: 11 checks, exit 0 = PASS | `pipeline\` |
| `app\TokoRetailApp` | .NET 8 API + dashboard (http://localhost:5002) | `app\TokoRetailApp` |
| `powerbi\tokoretail-sales.pbix` | Power BI report (reads the same mart) | `powerbi\` |
| `backups\` | `.bak` files + `promotions.log` (gitignored) | project root |

Data flow in one line: **OLTP → raw → stg → mart → API / Power BI**, with the
quality gate and the audit table watching every run.

---

## 2. Start everything (morning routine)

1. **SQL Server** — press **Win+R** → `services.msc` → *SQL Server (SQLEXPRESS)*
   must be **Running**. (It usually auto-starts; check anyway.)
2. **Pipeline** (only if data may be stale — e.g. you wrote to the source
   yesterday and want the mart fresh):

   ```powershell
   .\run-pipeline.ps1
   .\test-all.ps1        # must end with: GATE VERDICT: PASS
   ```

3. **App**:

   ```powershell
   cd ..\app\TokoRetailApp
   dotnet run --no-launch-profile --urls http://localhost:5002
   ```

4. **Browser** — open http://localhost:5002. Green KPI cards + a recent
   **SUCCESS** row in the Pipeline Monitor panel = healthy.

---

## 3. Daily operations

| Task | Command | Notes |
|---|---|---|
| Refresh the mart | `.\run-pipeline.ps1` | Idempotent — safe any time |
| Gate the data | `.\test-all.ps1` | Exit 0 = PASS, 1 = FAIL |
| Gate UAT instead | `.\test-all.ps1 -WhDb TokoRetailDW_UAT -OltpDb TokoRetail_UAT` | |
| Promote dev → UAT | `.\promote-to-uat.ps1` | Only AFTER the gate passes on dev |
| Safety backup | `.\backup-db.ps1 -Database TokoRetail` | Before risky changes |
| Restore | `.\restore-db.ps1 -Database TokoRetail` | Asks YES first |

**Golden rule:** dev → `test-all.ps1` → promote → acceptance test in UAT.
Never develop in UAT, never promote a red gate.

---

## 4. What "healthy" looks like

On the seed data (baseline — memorize these three numbers):

| Check | Healthy value |
|---|---|
| `GET /api/sales/summary` | **60** orders · **67,948,000** revenue · **453** units |
| `test-all.ps1` | 11/11 PASS, `GATE VERDICT: PASS`, exit 0 |
| Pipeline Monitor | Latest row **SUCCESS**, `raw_orders=60`, `fact_rows=150` |
| `04-verify.sql` | Revenue verdict **MATCH**, 0 orphan rows |

Any deviation = an incident. Work section 6.

---

## 5. Monitoring — where to look

1. **Dashboard → 🩺 Pipeline Monitor** — last 5 runs: status badge
   (RUNNING / SUCCESS / FAILED), counts, revenue. FAILED rows show the error
   in the tooltip.
2. **Audit table** — the source of truth behind the panel:

   ```sql
   SELECT TOP 10 * FROM ops.pipeline_runs ORDER BY run_id DESC;
   ```

3. **Health endpoint** — `GET http://localhost:5002/api/health` returns the
   environment, OLTP database, and the last run. Wire this into any real
   uptime monitor.
4. **Gate before trust** — `test-all.ps1` is the machine-checkable answer to
   "is the mart correct right now?".

---

## 6. Incident response

### 6.1 SQL Server is down (everything fails, error 26/40/timeout)

The engine can hang inside a *Running* service. Restart it from an **admin**
PowerShell (UAC prompt will appear):

```powershell
Start-Process powershell -Verb RunAs -Wait -ArgumentList `
  '-NoProfile','-Command','taskkill /F /IM sqlservr.exe; Start-Sleep 5; Start-Service -Name ''MSSQL$SQLEXPRESS'''
```

Then re-check `/api/health`. If the service will not start at all, check
Windows Event Viewer → Application Log → source *MSSQL$SQLEXPRESS*.

### 6.2 Pipeline run FAILED (audit row says FAILED)

1. Read the error: Pipeline Monitor tooltip, or
   `SELECT error_message FROM ops.pipeline_runs WHERE status = 'FAILED';`
2. Common causes:
   - *Invalid object name* → a database/script is missing; re-run the setup
     scripts in `sql\BUILD-STEP-BY-STEP.md` order.
   - *Cannot open database* → SQL Server is down (6.1) or the DB was dropped.
   - Connection timeout → engine hung (6.1).
3. Fix, then re-run `.\run-pipeline.ps1`. The pipeline is **idempotent** —
   a failed run never leaves half-loaded data (the land step is one
   transaction), so re-running is always safe.

### 6.3 Quality gate FAILED (exit 1)

**Do not promote. Do not trust the mart.** Read the FAIL rows — each one
maps to a cause:

| Failing check | Likely cause | Fix |
|---|---|---|
| 1–4 row counts | Pipeline did not run after source changes | `.\run-pipeline.ps1`, re-gate |
| 5–6 revenue/units | Transform bug or partial load | Re-run pipeline; if still red, check `sp_RefreshMart` changes |
| 7 orphans | Dimension missing for a fact row | Check `dim_*` refresh inside `sp_RefreshMart` |
| 8 NULLs | Source data has NULLs in required fields | Fix the source row, re-run |
| 9 duplicates | Double load (should be impossible — truncate-load) | Investigate before anything else |
| 10 value sanity | Negative qty/price entered | Fix via the source, re-run |
| 11 mart empty | Pipeline never ran, or transform failed | 6.2 |

If the data itself is corrupted beyond repair: restore from backup (section 7).

### 6.4 App returns 500 / dashboard shows "API error"

1. Is SQL Server running? (6.1)
2. Is the connection string in `appsettings.json` correct?
3. Read the app console — the stack trace names the failing query.
4. Restart the app; if it persists, the database state is suspect → gate
   (6.3) and backup/restore (7).

### 6.5 UAT is broken / stale

UAT is disposable by design — **re-promote**:

```powershell
.\test-all.ps1                                  # dev must be green first
.\promote-to-uat.ps1                            # rebuilds UAT from dev
```

### 6.6 Dev data is corrupted (bad experiment)

```powershell
.\backup-db.ps1 -Database TokoRetail            # snapshot current state first
.\restore-db.ps1 -Database TokoRetail           # restore newest backup (asks YES)
.\run-pipeline.ps1                              # rebuild the mart from source
```

---

## 7. Backup & restore

- **Scripts:** `backup-db.ps1` (BACKUP … WITH INIT, CHECKSUM) and
  `restore-db.ps1` (RESTORE … WITH REPLACE, moves files to instance defaults).
- **Location:** `..\backups\` — **gitignored**; backups never enter git.
- **Retention:** 5 newest `.bak` per database (both scripts enforce it).
- **When to back up:** before schema changes, before data experiments, and
  after every successful promotion (promote already does this).
- **Restore discipline:** `restore-db.ps1` shows the backup's timestamp
  first and asks you to type **YES** — read the date, make sure it is the
  state you want, then confirm. `-Force` exists for automation only.

---

## 8. Scheduled runs (the production pattern)

Real platforms run the pipeline on a schedule. Locally, Windows Task
Scheduler can do the nightly run + gate (run once as your normal user):

```powershell
schtasks /Create /TN "TokoRetail nightly ELT" /SC DAILY /ST 02:00 `
  /TR "powershell -NoProfile -ExecutionPolicy Bypass -File C:\Users\ketya\tokoretail-project\pipeline\run-pipeline.ps1"
```

In Azure the same job is the ADF trigger in `azure\adf\` (nightly schedule on
`pl_elt`) — same SQL, different orchestrator.

---

## 9. Escalation

| Situation | Action |
|---|---|
| Gate red, cause unknown | Do not promote. Restore from backup, re-run pipeline, re-gate. |
| Data loss suspected | Restore newest backup (7), then re-run pipeline. |
| SQL Server will not start | Event Viewer; worst case rebuild databases from `sql\` scripts (they are the source of truth for structure). |
| Everything red after a change | `git log` → find the last green commit → `git checkout` it → rebuild. Git is the safety net for code; backups are the safety net for data. |

> **The two safety nets, memorized:** *code* comes back with **git**,
> *data* comes back with **backups**. Every procedure in this runbook is one
> of those two moves.