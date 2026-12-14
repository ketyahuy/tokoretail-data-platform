# App — Build and run the web dashboard from scratch (every step)

> ASP.NET Core 8 Minimal API + Dapper + vanilla HTML/CSS/JS dashboard.
> ~5 minutes. Assumes: SQL Server running and the pipeline has been run at
> least once (`TokoRetailDW.mart` has 150 fact rows — see
> `..\pipeline\BUILD-STEP-BY-STEP.md`).

---

## 0. Before you start

1. **.NET 8 SDK** installed. On this machine `dotnet` is **not on PATH**, so
   always use the full path: `C:\Program Files\dotnet\dotnet.exe`.
2. SQL Server `localhost\SQLEXPRESS` running.
3. Pipeline run once — baseline: **60 orders / $67,948,000 / 453 units**.
4. The connection string lives in `TokoRetailApp\appsettings.json` and points
   at `localhost\SQLEXPRESS`, database `TokoRetailDW`, Windows auth.

---

## 1. Start the app

```powershell
cd C:\Users\ketya\tokoretail-project\app\TokoRetailApp
& "C:\Program Files\dotnet\dotnet.exe" run --no-launch-profile --urls http://localhost:5002
```

Wait for this line before continuing:

```
Now listening on: http://localhost:5002
```

Leave this window open — closing it stops the app.

---

## 2. Open the dashboard

Open **http://localhost:5002** in a browser. You should see:

- **KPI cards:** Orders **60** · Revenue **$67,948,000** · Units **453**
- **Monthly revenue trend** (line chart, 11 months) and **top products** (bar chart)
- **Refresh toolbar:** last-updated timestamp, auto-refresh interval, and a
  **change-glow** on KPI cards when a value changes
- **Write panel** (product price + new order forms) — used in step 4

---

## 3. Check the API endpoints

Open each URL in the browser (or use `Invoke-RestMethod`):

| Method | Endpoint | What it returns |
| --- | --- | --- |
| GET | `/api/health` | `{ "status": "ok", "time": ... }` |
| GET | `/api/sales/summary` | Orders / Revenue / Units (KPI cards) |
| GET | `/api/sales/monthly` | Revenue per month (trend chart) |
| GET | `/api/sales/top` | Top products by revenue (bar chart) |
| GET | `/api/catalog` | Customers + products for the write-form dropdowns |
| POST | `/api/products/price` | Writes a new unit price to the **OLTP source** |
| POST | `/api/orders` | Writes a new order + line item to the **OLTP source** |
| POST | `/api/pipeline/run` | Runs the real ELT (land → transform → verify) |

Quick test:

```powershell
Invoke-RestMethod http://localhost:5002/api/sales/summary
```

> Architecture rule: **all reads come from the mart** (`TokoRetailDW`),
> **all writes go to the OLTP source** (`TokoRetail`) — never the reverse.

---

## 4. Try the real write path (end-to-end)

This is the interview highlight: an input writes to the **source system** and
propagates through the **real pipeline** — no simulator involved.

**Write 1 — change a price:**

1. In the dashboard write panel, select product **Desk**, enter price
   **500000**, save.
2. What happens automatically:
   - API runs `UPDATE [TokoRetail].dbo.products SET unit_price = 500000 ...`
   - API calls the pipeline (`POST /api/pipeline/run`): land → `sp_RefreshMart`
     → verify
   - Dashboard refreshes; the **Desk price change re-prices every Desk fact
     row** (28 units × +50,000).
3. Expected: Revenue **67,948,000 → 69,348,000** with the change-glow.

**Write 2 — add an order:**

1. In the write panel, pick a customer and product, quantity **2**, save.
2. Expected: Orders **60 → 61**, Revenue **+1,000,000**, Units **453 → 455**.

**Restore the baseline afterwards:**

```powershell
cd C:\Users\ketya\tokoretail-project\pipeline
.\invoke-sqlfile.ps1 -File ..\sql\01-oltp-setup.sql   # rebuilds clean source
.\run-pipeline.ps1                                    # rebuilds the mart
```

Back to **60 / 67,948,000 / 453**.

---

## 5. Stop the app

Press **Ctrl+C** in the PowerShell window that is running the app.

---

## Troubleshooting

| Problem | Fix |
| --- | --- |
| *'dotnet' is not recognized* | Use the full path `& "C:\Program Files\dotnet\dotnet.exe"` (step 1). |
| Port 5002 already in use | Use another port: `--urls http://localhost:5003` (and open that URL). |
| Dashboard loads but shows 0 / empty | The pipeline has not been run — run `..\pipeline\run-pipeline.ps1`, then refresh the browser. |
| *Server not found / login failed* | SQL Server not running, or instance name differs — check `appsettings.json` and `services.msc`. |
| KPIs look stale after a direct SQL change | The app only auto-runs the pipeline after its **own** writes — run `run-pipeline.ps1` manually, then refresh. |
