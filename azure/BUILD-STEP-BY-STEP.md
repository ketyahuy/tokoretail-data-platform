# Azure — Deploy the cloud platform from scratch (every step)

> Deploys the cloud twin of the local setup: **Azure SQL** (OLTP + warehouse),
> **Storage account** (raw landing) and **Data Factory** (the ELT). ~20 minutes.
> ⚠ Requires an **Azure subscription** (free: https://azure.microsoft.com/free/
> — $200 credit, 12 months). No subscription yet? Everything is already built
> and verified **locally** — use this guide when you are ready, or use it to
> explain the architecture in an interview.

---

## 0. Before you start

What `main.bicep` creates in one deployment:

| Resource | Purpose |
| --- | --- |
| Azure SQL server + `TokoRetail` DB | Cloud OLTP source (DTU Basic) |
| Azure SQL server + `TokoRetailDW` DB | Cloud warehouse (raw / stg / mart) |
| Firewall rule | Allows Azure services to reach the SQL server |
| Storage account | Data Lake Gen2 — raw file landing zone |
| Data Factory | Runs the ELT pipeline (JSON artifacts in `adf\`) |

Cost note: DTU Basic + small storage is a **few USD/month**. Delete everything
when done (step 7).

### No Azure account yet? Create the free one (about 10 minutes)

One-time setup — do this before step 1:

1. Open **https://azure.microsoft.com/free/** → **Start free**
   (or *"Continue with your Microsoft account"*).
2. **Sign in** with a Microsoft account (Outlook / Hotmail / Live) — or
   create one on the spot.
3. **Phone verification** — you'll get an SMS code.
4. **Identity verification** — a credit/debit card (Visa/Mastercard). This
   only proves you are a real person: you are **not charged** for free-tier
   use. What you get:
   - **$200 credit** to spend in the first 30 days
   - **12 months** of popular free services
   - This deployment (2× DTU Basic + small storage + ADF) costs a few
     USD/month — well inside the credit.
5. Fill in your profile (country, individual/company) → **Sign up**.
6. You land in the portal (https://portal.azure.com) with a **Pay-As-You-Go**
   subscription — that is normal and correct; the credits apply automatically.

**While you are in the portal, set a budget alert** (the single most
important production habit): *Cost Management + Billing → Budgets → e.g.
$20/month, email at 50% and 90%*. Same rule as `docs\AZURE-PRODUCTION.md`
§0 — and remember step 7 deletes everything in one command when you are
done, so no orphaned bills.

---

## 1. Install the Azure CLI

```powershell
winget install -e --id Microsoft.AzureCLI
```

(Or download from https://aka.ms/installazurecli.) Verify in a **new**
terminal:

```powershell
az --version
```

---

## 2. Deploy the infrastructure

```powershell
cd C:\Users\ketya\tokoretail-project\azure
.\deploy.ps1
```

The script walks you through:

1. **Sign in** — a browser window opens for your Microsoft account.
2. **SQL admin password** — type a strong one (16+ chars, upper + lower +
   digit + symbol). You need it to connect; login name is `sqladmin`.
3. **Create + deploy** — resource group `rg-tokoretail` in `southeastasia`,
   then `main.bicep` is applied.
4. **Outputs** — prints the SQL server FQDN, storage account name and Data
   Factory name. **Copy the SQL FQDN** — you need it in steps 3–5.

Options: `.\deploy.ps1 -Location "eastasia" -Prefix tokoretail`
(prefix must be globally unique — change it if the deploy fails on a name clash).

---

## 3. Create the databases' contents

Azure SQL uses **SQL authentication** (not Windows auth), so use Azure Data
Studio or SSMS instead of the local PowerShell runner:

1. Connect to `<your-sql-server>.database.windows.net`, login `sqladmin` +
   the password from step 2. (If the portal offers to add your client IP to
   the firewall, accept.)
2. Open and execute, **in this order**:
   - `..\sql\01-oltp-setup.sql` (source data)
   - `..\sql\02-warehouse-setup.sql` (raw / stg / mart)
   - `..\sql\03-transform-proc.sql` (`sp_RefreshMart`)
   - `..\sql\05-adf-support.sql` (`sp_ResetRaw` — required by the ADF pipeline)

---

## 4. Import the Data Factory artifacts

Full details in `adf\README.md`. Short version:

1. Portal → your **Data Factory** → **Launch studio**.
2. **Manage → Linked** — create two linked services via the **code view**
   (`</>` icon): paste each object from `adf\linked-services.json`, set the
   `server` parameter to your SQL FQDN, replace `REPLACE_ME` with the SQL
   password.
3. **Datasets** — same trick with `adf\datasets.json` (two objects).
4. **Pipelines → +** → name it `pl_elt` → code view → paste
   `adf\pl-elt.json` → **Save**.
5. **Triggers** — paste `adf\trg-daily-0200.json` (nightly 02:00) and attach
   it to `pl_elt`.

Pipeline shape: `sp_reset_raw → copy_tables_to_raw (ForEach: 4 tables) →
sp_refresh_mart` — the exact twin of `pipeline\run-pipeline.ps1`.

---

## 5. Run and verify the cloud pipeline

1. In the studio, open `pl_elt` → **Debug run** → watch each activity go green.
2. Verify in Azure Data Studio (query the `TokoRetailDW` database):

   ```sql
   SELECT COUNT(DISTINCT order_id) AS Orders,
          SUM(line_revenue)        AS Revenue,
          SUM(qty)                 AS Units
   FROM mart.fact_sales;
   ```

   Expected: **60 / 67,948,000 / 453** — the same baseline as local.
3. The trigger then re-runs it nightly at 02:00 automatically.

---

## 6. (Optional) Point the app and Power BI at Azure

- **App:** edit `app\TokoRetailApp\appsettings.json` — server = your SQL FQDN,
  and switch to SQL auth (`User ID=sqladmin;Password=<your-password>`) or a
  managed identity. Enforce TLS (default on Azure SQL).
- **Power BI:** same server in the SQL Server connector
  (see `..\powerbi\README.md`).

---

## 7. Clean up (avoid ongoing charges)

```powershell
az group delete -n rg-tokoretail --yes
```

Removes every resource created by the deployment in one command.

---

## Troubleshooting

| Problem | Fix |
| --- | --- |
| *az is not recognized* | Install the CLI (step 1), then open a **new** terminal. |
| Deploy fails on a resource name | Names are globally unique — retry with `-Prefix <other-name>`. |
| Cannot connect from Azure Data Studio | Add your client IP: portal → SQL server → Firewall → add your IP (or accept the portal's prompt). |
| ADF debug run fails on the first activity | `sql\05-adf-support.sql` was not run — `raw.sp_ResetRaw` is missing. |
| Linked service test connection fails | Check the `server` FQDN and that `REPLACE_ME` was replaced with the real password. |
