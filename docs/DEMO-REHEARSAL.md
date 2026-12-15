# 🎤 Demo Rehearsal Script

> **Purpose:** practise the complete platform story once, out loud, as if an
> interviewer were watching. Run it 1–2 days before the interview and once
> more on the morning of. Total: about 30 minutes.
>
> **Rule of the rehearsal:** every act has three parts — *do it*, *see the
> expected result*, *say the line*. The "say" part is the interview skill;
> the commands are just proof.

---

## 0. Pre-flight (2 minutes, do this first)

| # | Check | How | Expected |
|---|-------|-----|----------|
| 1 | SQL Server running | `services.msc` → *SQL Server (SQLEXPRESS)* | **Running** |
| 2 | App running | see command below | `Now listening on: http://localhost:5002` |
| 3 | Dashboard loads | browser → http://localhost:5002 | KPI cards show numbers, footer says API ok |
| 4 | GitHub repo open | https://github.com/ketyahuy/tokoretail-data-platform | CI badge **green** |

Start the app (a new terminal):

```powershell
cd C:\Users\ketya\tokoretail-project\app\TokoRetailApp
& "C:\Program Files\dotnet\dotnet.exe" run --no-launch-profile --urls http://localhost:5002
```

> If SQL Server is stopped: `services.msc` → right-click *SQL Server
> (SQLEXPRESS)* → **Start**. Full incident steps: `docs/RUNBOOK.md`.

---

## 1. The 60-second pitch (memorise this one)

> "I built a complete data engineering platform as a working system, not a
> slide. A retail OLTP database feeds an ELT pipeline that lands data into a
> raw layer, transforms it in version-controlled T-SQL into a star schema,
> and serves it three ways: a .NET API with a live dashboard, a Power BI
> report, and a quality gate that must pass before anything is promoted from
> dev to UAT. Every push to GitHub runs three automated gates — secret scan,
> the full pipeline plus an 11-check quality gate on a throwaway SQL Server
> container, and an app build. And I can show you a real write: I change a
> price in the source system, the pipeline runs, and every number downstream
> updates — with an audit row proving it."

Practise it until it is 60 seconds, no notes.

---

## 2. The walkthrough — five acts (about 15 minutes)

### Act 1 — The platform works (read path, 3 min)

**Do:** open http://localhost:5002. Point at the three KPI cards, the monthly
trend chart, the top-5 table. Then open the **Pipeline Monitor** panel at the
bottom.

**See:**
- KPIs: **60 orders · 67,948,000 revenue · 453 units**
- Pipeline Monitor: recent runs, all **SUCCESS**, with row counts

**Say:** "The dashboard reads only from the mart — a star schema with one
fact table at a declared grain: one row per order line. The API never touches
the OLTP database for reads. That separation is the whole point of a
warehouse: reports never slow down or break the system of record."

### Act 2 — The write path (the wow moment, 4 min)

**Do:** in the **✍️ Write to Source (OLTP)** panel:
1. Product: pick **Desk** (current price 450,000)
2. New price: **500,000**
3. Click **Update price & run pipeline**

**See:**
- The status line confirms the write + pipeline run
- KPI revenue jumps: **67,948,000 → 69,348,000** (Desk has 28 units; 28 × 50,000 = +1,400,000)
- Orders (60) and units (453) do **not** change — only price moved
- Pipeline Monitor: a new row, **SUCCESS**, with the new counts

**Say:** "The app can only write through stored procedures — `sp_UpdateProductPrice`
— never raw SQL, that's the security model. The write lands in OLTP, the
pipeline re-runs the full ELT, and because the mart is rebuilt from scratch
every time, every downstream number is consistent within seconds. The audit
table is the evidence: when did it run, did it succeed, how many rows."

*(If asked why past orders reprice: honest answer — "the fact stores the
current product price at refresh time; a production system would keep price
history with an SCD Type 2 dimension. That's a known, documented simplification —
see the ADRs and AZURE-PRODUCTION.md.")*

### Act 3 — Restore the baseline (1 min)

**Do:** set Desk back to **450,000**, click **Update price & run pipeline** again.

**See:** KPIs return to exactly **60 / 67,948,000 / 453**.

**Say:** "This is why truncate-load is my default: the mart is fully
recomputed from the source every run, so it is idempotent — run it twice,
same result, and a mistake is always recoverable by fixing the source and
re-running."

### Act 4 — Quality gate + promotion (3 min)

**Do:** in a terminal:

```powershell
cd C:\Users\ketya\tokoretail-project\pipeline
.\test-all.ps1
```

**See:** 11 checks, all **PASS**, and the process exit code is **0**
(check with `echo $LASTEXITCODE` if you want to show it).

**Say:** "This is the quality gate — 11 automated checks: row counts,
revenue reconciliation between raw and mart, orphan keys, null keys, date
coverage. Exit code 0 means PASS. The rule of this platform: nothing is
promoted unless the gate passes."

Then promote dev → UAT:

```powershell
.\promote-to-uat.ps1
```

**See:** backup taken → restored into `TokoRetailDW_UAT` → verified → a line
appended to `backups\promotions.log`.

**Say:** "UAT is a frozen acceptance environment — it is only ever built by
promotion, never edited by hand. That gives us a clean answer to 'what
exactly did we accept?'"

### Act 5 — CI on GitHub (3 min)

**Do:** open the repo page. Show the **badge**, click it, open the latest
**green run**. Walk the three jobs: Secret scan → SQL setup + ELT + quality
gate → .NET app build.

**Say:** "Every push runs the same gates as my local machine, automatically:
first a secret scan because secrets must never enter the repo; then a real
SQL Server container — throwaway, dies with the job — where the full ELT runs
and the 11-check gate decides pass or fail; then the app must compile.
Cheapest gate first, so failures are fast and obvious."

**The debugging story (this is a strength — tell it):**
> "My first CI run failed, and that was the point. First failure: I passed
> `-Server localhost,1433` unquoted — in PowerShell the comma is the array
> operator, so the script received an array, not a string. Second failure:
> the workflow created the databases but never ran the script that creates
> `mart.sp_RefreshMart`, so the pipeline couldn't find the transform. Both
> fixes were one-liners, both were caught by the gate design doing exactly
> its job, and the third run was green — twice in a row."

Interviewers love this: it proves you can read a failing log and fix a
pipeline, which is the actual job.

---

## 3. Interview Q&A (the likely questions, short answers)

| Question | Answer (2–4 sentences) |
|---|---|
| **Why ELT and not ETL?** | Land first, transform in the warehouse with version-controlled SQL. The transform lives in `sp_RefreshMart` in git — reviewable, testable, and the same code runs locally and in CI. ETL tools hide logic; here the logic is the artefact. |
| **Why truncate-load instead of incremental?** | At this scale (hundreds of rows) a full rebuild takes seconds and is idempotent — every run produces the same result, and failures are always recoverable. I documented exactly when I'd switch to incremental loads and how (AZURE-PRODUCTION.md). |
| **Why is the write path stored-procedures only?** | Least privilege and auditability: the app login can only execute two procedures, never run arbitrary SQL. Injection-resistant by design, and every write goes through a reviewed, versioned code path. |
| **Why separate dev and UAT?** | Dev is where changes happen; UAT is frozen and only built by promotion (backup → restore → verify, logged). It gives a clean acceptance story and a safe rollback: UAT is always the last promoted, gate-passing state. |
| **Why three CI gates in that order?** | Cheap-first: secret scan takes seconds and protects the repo; the SQL job proves the data pipeline; the app build proves the code. A failure at gate 1 costs 10 seconds, not 5 minutes. |
| **What happens if the pipeline fails mid-run?** | The land step is one transaction — all-or-nothing, raw is never half-loaded. The audit row is closed as FAILED with the error message, the script exits non-zero, and the gate blocks promotion. |
| **How do you know the data is correct?** | 11 automated checks: raw↔mart row reconciliation, revenue totals, orphan and null keys, date coverage. Plus the audit table answers "when did it last run and did it succeed?" for every environment. |
| **Why is the fact grain one row per order line?** | Because every consumer aggregates up from that grain — by month, by product, by customer — and never down. Declaring the grain first is what prevents double-counting when joins multiply rows. |
| **What breaks at 100× scale, and what's the fix?** | Truncate-load stops being cheap and the single-server model hits limits. The fix is documented, not hypothetical: Azure SQL elasticity, incremental loads with watermarks, SCD2 dimensions, ADF orchestration — all mapped in AZURE-PRODUCTION.md and the Bicep/ADF artefacts. |
| **Why does the app read the mart, not the OLTP?** | Reports and dashboards must not compete with the system of record for locks or slow it down. The mart is modelled for reading (star schema, pre-joined dimensions); the OLTP is modelled for writing. |

---

## 4. If something breaks during the demo (recovery)

| Symptom | Fix | Reference |
|---|---|---|
| Dashboard shows no data / API error | SQL Server stopped → start *SQL Server (SQLEXPRESS)* in `services.msc`, refresh the page | `docs/RUNBOOK.md` |
| App won't start | Port busy or not running → re-run the start command from §0; check the terminal for the error | `docs/RUNBOOK.md` |
| KPIs look wrong after the write demo | Re-run the pipeline (**Run pipeline only**) — truncate-load recomputes everything from source | Act 3 above |
| Gate fails locally | Read the FAIL line — it names the check; fix the cause, re-run. Never promote on a red gate | `pipeline/BUILD-STEP-BY-STEP.md` |
| CI red on GitHub | `gh run view <id> --log-failed` shows the exact step and error | the debugging story, Act 5 |
| Anything deeper | The runbook has start/stop, monitoring, incident response, backup/restore | `docs/RUNBOOK.md` |

---

## 5. Numbers to memorise

| Number | What it is |
|---|---|
| **60 / 67,948,000 / 453** | orders / revenue (US$) / units — the baseline, verified in dashboard, Power BI, and SQL |
| **150** | fact rows (one per order line — the declared grain) |
| **12 / 15** | customers / products in the source |
| **11 months** | order history (no Feb 2026 — a deliberate gap the quality checks tolerate) |
| **Desk: 12,600,000 · 28 units @ 450,000** | top product — the one used in the write demo |
| **11 / 3 / 8** | quality checks / CI gates / architecture decisions (ADRs) |

---

*Rehearse in this order: pitch (§1) → acts 1–5 (§2) → Q&A (§3). When all five
acts run smooth twice in a row, you are ready.*