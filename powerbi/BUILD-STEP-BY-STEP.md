# Power BI — Build the report from scratch (every click)

> For **Power BI Desktop 2.160 (26.11)**. Rebuilds `tokoretail-sales.pbix`
> from an empty ("Untitled") report. ~15 minutes.
> Assumes: SQL Server `localhost\SQLEXPRESS` running, pipeline already run
> (`TokoRetailDW.mart` has 150 fact rows).

---

## 0. Before you start

1. Power BI Desktop is open. If you see a **start screen** (recent files /
   templates), close it with the **X** (top-right) or press **Esc** — you
   should see an empty white canvas titled *Untitled*.
2. If a *"Work or organizational account"* popup appears, close it (you
   don't need to sign in for a local report).

---

## 1. Connect to the data

1. Ribbon **Home** → click **Get data** (left side).
   - If a **Data hub** pane opens on the right: type `SQL Server` in the
     search box → click **SQL Server** in the results.
2. The **SQL Server** dialog opens. Fill in:
   - **Server name:** `localhost\SQLEXPRESS`
   - **Data connectivity mode:** `Import` (the default — leave it)
   - **Authentication:** `Windows` (the default — uses your Windows account,
     which is the SQL Server admin on this machine)
3. Click **Connect**.
   - First time only: a firewall/privacy prompt may appear — accept it.
   - If a **Privacy level statement** dialog appears: choose **Public** for
     both levels → **Connect**.

## 2. Load the four mart tables

The **Navigator** window opens (tree on the left, preview on the right).

1. In the tree, expand: `localhost\SQLEXPRESS` → `TokoRetailDW` → **Tables**.
2. You will see tables named **with the schema prefix** (Desktop shows
   `schema table`, not `schema.table`):
   - `mart fact_sales`
   - `mart dim_date`
   - `mart dim_customer`
   - `mart dim_product`
3. Click `mart fact_sales`, then **Ctrl+click** each of the other three so
   all four are selected (highlighted).
4. Click **Load** (bottom-right). Do **not** click *Transform data* — no
   cleaning is needed; the mart is already clean.
5. Wait a few seconds. Status bar bottom-left: *"There are now 4 tables
   loaded in your report."*

> **Rule:** only the mart — never `raw`/`stg`/OLTP tables in a BI model.
> If you see them in the Navigator, just don't select them.

## 3. Check the model

1. On the **left vertical rail** (three icons), click the **Model** icon
   (the middle one — looks like diagram boxes).
2. You should see 4 table boxes with **relationship lines** between them —
   Power BI auto-detected them from the foreign keys:
   - `mart dim_date[date_key]` 1 → * `mart fact_sales[date_key]`
   - `mart dim_customer[customer_key]` 1 → * `mart fact_sales[customer_key]`
   - `mart dim_product[product_key]` 1 → * `mart fact_sales[product_key]`
3. **If a line is missing:** drag the dim's key column onto the fact's
   matching key column (e.g. `dim_date[date_key]` onto `fact_sales[date_key]`).
   Cardinality must show **1:***, filter direction **Single** (defaults are fine).
4. **Mark the date table** (enables time-intelligence DAX):
   - In the **Data** pane (left), click `mart dim_date` to select it.
   - A new ribbon tab **Table tools** appears at the top → click it.
   - Click **Mark as date table** → in the dropdown choose `full_date`.

## 4. Create the three measures

> ⚠️ The table names contain a **space** (`mart fact_sales`), so in DAX they
> must be wrapped in **single quotes**: `'mart fact_sales'[column]`.

For each measure below:

1. Ribbon **Modeling** → click **New measure**.
2. A formula bar appears above the canvas. Type the measure **exactly**:
3. Click the **✓ Commit** checkmark (or press **Enter**). The measure now
   appears in the Data pane under `mart fact_sales` (with a calculator icon).

| # | Measure (paste exactly) |
|---|---|
| 1 | `Total Revenue = SUM ( 'mart fact_sales'[line_revenue] )` |
| 2 | `Total Orders = DISTINCTCOUNT ( 'mart fact_sales'[order_id] )` |
| 3 | `Total Units = SUM ( 'mart fact_sales'[qty] )` |

Optional extras (same procedure, from `measures.dax`): `Average Order Value`,
`Revenue YTD`, `Product Revenue Rank`.

**Number format for revenue:** in the Data pane click `Total Revenue` →
**Modeling** ribbon → **Format** dropdown → choose `$ #,##0` (or type
`"$"#,##0` in the custom format box). Now it shows as `$67,948,000`.

## 5. Build the KPI cards (three cards, top row)

1. Ribbon **Insert** → click the **Card** icon (under *New visual*).
   An empty card appears on the canvas.
2. Drag the card to the **top-left** of the canvas.
3. With the card selected, look at the **Visualizations** pane (right) →
   **Build visual** tab → **Fields** well (dragged here or click the field
   name to add).
4. In the **Data** pane, find the three measures (under `mart fact_sales`,
   calculator icons). Drag them **one at a time** into the card's **Fields**
   well — they stack vertically inside the card.
5. Repeat steps 1–4 two more times → you now have **three cards**:
   - Card 1: `Total Orders` only → drag to top-left
   - Card 2: `Total Revenue` only → top-middle
   - Card 3: `Total Units` only → top-right
   (Or keep one card with all three stacked — both are fine.)
6. **Sanity check now:** the cards must show **60**, **67,948,000**, **453**.
   If they do, your connection + model + measures are all correct.

## 6. Build the top-products bar chart

1. Ribbon **Insert** → click the **Stacked bar chart** icon (horizontal
   bars). Drag the visual to the **top-right** / middle-right.
2. **Visualizations** pane → **Fields** well:
   - Expand `mart dim_product` → drag **`product_name`** into **X-axis**.
   - Drag the measure **`Total Revenue`** into **Y-axis**.
3. **Sort descending** (Desk must be on top):
   - Click the **…** (ellipsis) at the top-right corner **of the visual** →
     **Sort axis** → `Total Revenue`.
   - Then click the **sort descending** button in the visual's header
     (the ↓A / arrow-down icon next to the ellipsis).
4. Expected: 15 bars, **Desk** highest (12,600,000), then Webcam, Bookshelf,
   Headset, Chair.

## 7. Build the monthly trend line chart

1. Ribbon **Insert** → click the **Line chart** icon. Drag it to the
   **bottom-left** / bottom area.
2. **Fields** well:
   - Expand `mart dim_date` → drag **`month`** into **X-axis**.
   - Drag **`Total Revenue`** into **Y-axis**.
3. Expected: a line with **11 points** (months 1, 3–12 — there is no
   February in the seed data; a gap at 2 is correct).
4. If the X-axis looks aggregated (weird totals): click the small **dropdown
   arrow** next to `month` in the X-axis well → choose **Don't summarize**.

## 8. Titles & polish (optional)

For each visual: select it → **Visualizations** pane → **Format** tab (the
paintbrush icon) → expand **Elements** → **Title** → toggle **On** → type:

- Card 1: `Orders` · Card 2: `Revenue (US$)` · Card 3: `Units`
- Bar chart: `Top Products by Revenue`
- Line chart: `Monthly Revenue Trend (2026)`

Page title: click empty canvas → **Format** tab → **Page title** → On →
`TokoRetail Sales`.

## 9. Verify against the source of truth

Run the reconciliation once more (PowerShell):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ..\pipeline\invoke-sqlfile.ps1 -File ..\sql\04-verify.sql
```

The Power BI cards must equal the `04-verify.sql` summary row:
**60 orders / 67,948,000 revenue / 453 units** — and the web dashboard at
http://localhost:5002 shows the same. *One warehouse, three consumers.*

## 10. Save

1. **File** → **Save as**.
2. Navigate to `C:\Users\ketya\tokoretail-project\powerbi\`.
3. Name it `tokoretail-sales-rebuild.pbix` — **do not overwrite** the
   verified `tokoretail-sales.pbix` unless you mean to.
4. Click **Save**.

## 11. Refresh after a pipeline run

Power BI in **Import** mode holds a copy of the data. After any
`POST /api/pipeline/run` (or `run-pipeline.ps1`):

- Ribbon **Home** → **Refresh**. The cards/charts update to the new numbers.

That manual click is the demo point: *one warehouse, many consumers — each
refreshing on its own schedule.*

---

## Troubleshooting

| Problem | Fix |
|---|---|
| Navigator shows no tables / connection fails | Check the SQL service: `services.msc` → **SQL Server (SQLEXPRESS)** must be *Running*. Server name must be exactly `localhost\SQLEXPRESS` (backslash). |
| *"A connection was successfully established … but an error occurred during the login process"* | Certificate/encryption quirk. Retry; if it persists, use **Authentication: Database** with a SQL login (requires enabling mixed-mode auth in SSMS → Server Properties → Security). |
| DAX error *"A table of columns or levels was expected"* | Missing single quotes around the table name: use `'mart fact_sales'[line_revenue]`, not `mart fact_sales[line_revenue]`. |
| Relationships missing in Model view | Create manually (§3 step 3): drag dim key → fact key; confirm 1:* and Single direction. |
| Cards show blank / 0 | The pipeline hasn't run, or you loaded the wrong database. Re-run `run-pipeline.ps1`, then **Home → Refresh**. |
| Line chart X-axis shows sums | `month` field dropdown in X-axis well → **Don't summarize**. |
| Visual says *"Couldn't load data"* after editing SQL | The mart was rebuilt; **Home → Refresh**. |
