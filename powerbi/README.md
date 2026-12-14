# Power BI — TokoRetail sales report

Builds the **same dashboard as the web app** (`http://localhost:5002`) but in
Power BI, connected to the **same mart** — proving one warehouse feeds
multiple consumers (Ch. 08–09, Ch. 21).

> **Status: built & verified.** `tokoretail-sales.pbix` in this folder is a
> working report (PBIR format, Power BI Desktop 26.11) whose KPI card shows
> **60 orders / 67,948,000 revenue / 453 units** — identical to the API and
> `sql\04-verify.sql`. The guide below is how it was built and how to rebuild
> it from scratch.

## Prerequisites

- Power BI Desktop (free — `winget install Microsoft.PowerBI`)
- The local pipeline already run (`pipeline\run-pipeline.ps1`), so
  `TokoRetailDW.mart` has data

## 1. Connect to the mart

> 📌 **Want every single click?** See [`BUILD-STEP-BY-STEP.md`](BUILD-STEP-BY-STEP.md)
> — the full click-by-click walkthrough (connect → load → model → measures →
> visuals → save → refresh), with troubleshooting. The summary is below.

1. Power BI Desktop → **Get Data** → **SQL Server** → **Connect**.
2. Server: `localhost\SQLEXPRESS` (after Azure deploy: the SQL FQDN from
   `azure\deploy.ps1` outputs, database stays `TokoRetailDW`).
   Authentication: **Database** + your SQL login (local: leave blank /
   Windows if prompted; Azure: `sqladmin` + password).
3. **Data connectivity mode: Import** (fastest for demos; interview answer
   below explains Import vs DirectQuery).
4. Expand → select the four **mart** tables: `fact_sales`, `dim_date`,
   `dim_customer`, `dim_product` → **Load**.

> Only the mart. Never raw/stg/OLTP in a BI model — that's the whole point
> of the star schema (Ch. 03, Ch. 20).

## 2. Check the model

**Modeling** tab relationships should auto-detect (all via keys):

```
dim_date[date_key]      1 ──── * fact_sales[date_key]
dim_customer[customer_key] 1 ── * fact_sales[customer_key]
dim_product[product_key]        1 ── * fact_sales[product_key]
```

Then: select `dim_date` → **Table tools** → **Mark as date table** →
column `full_date` (enables the time-intelligence measures).

## 3. Add measures

Create each measure from `measures.dax` (Modeling → **New measure**).
At minimum: `Total Revenue`, `Total Orders`, `Total Units`,
`Revenue YTD`, `Product Revenue Rank`.

## 4. Build the report page

The saved `tokoretail-sales.pbix` already contains these visuals (layout:
KPI card top-left, stacked bar top-right, line chart bottom-left):

| Visual | Fields | Mirror of |
|---|---|---|
| Card ×3 | `Total Orders`, `Total Revenue`, `Total Units` | web app KPI cards |
| Stacked bar chart | axis `dim_product[product_name]`, values `Total Revenue` (sort desc) | top-products table |
| Line chart | axis `dim_date[month]`, values `Total Revenue` | trend chart |
| Slicers *(optional, not added)* | `dim_customer[city]`, `dim_customer[segment]`, `dim_product[category]` | (bonus — the web app lacks this) |

Sanity check: cards must show **60 orders / 67,948,000 revenue / 453 units**
— identical to the API and `sql\04-verify.sql`. One source of truth, three
consumers. That sentence is your interview punchline.

> **Tip:** the `.pbix` is a zip of JSON + a compressed `DataModel`. Edit the
> report by hand in Desktop, not by unzipping — Desktop 26.11 rejects packages
> re-zipped by external tools ("file is corrupted"), even when the contents are
> byte-identical.

## 5. (Optional) Publish

`tokoretail-sales.pbix` is already saved in this folder. To publish: sign in
with a Power BI account → **Publish** → *My Workspace*. (Sharing with a local
SQL Server later needs an On-Premises Data Gateway — Ch. 09.)

## Interview answers (Ch. 08–09)

- **Import vs DirectQuery?** Import: data lands in the model's compressed
  cache → fast visuals, works offline; fine at this size. DirectQuery:
  queries hit SQL Server live → freshest data, no capacity needed, but
  slower and depends on the warehouse being up. Hybrid (Composite) for
  large histories.
- **Why a star schema in Power BI?** VertiPaq loves it: few wide dimension
  joins, one fact table, auto date tables, DAX time intelligence works.
- **Where does refresh happen?** Nowhere in PBI — the mart is rebuilt by the
  pipeline (ADF nightly / local script); PBI just re-imports (schedule
  refresh in the service).