# DATA DICTIONARY — TokoRetail Data Platform

> Every table, every column, what it means. Written for analysts, new
> engineers, and interviewers: *you should be able to explain any column in
> this platform.*
>
> Databases: **TokoRetail** (OLTP source) and **TokoRetailDW** (warehouse:
> `raw` / `stg` / `mart` / `ops` schemas). UAT mirrors both with a `_UAT`
> suffix.

---

## Conventions (read this first)

| Convention | Meaning |
|---|---|
| `_loaded_at` | On every `raw` table: UTC timestamp of when the row landed. The ELT's fingerprint — raw is a faithful copy *plus* load metadata. |
| Truncate-load | Every pipeline run TRUNCATEs and re-inserts `raw`, then rebuilds `stg`/`mart`. Runs are idempotent — no duplicates, ever. |
| Declared grain | Every fact/dimension table states its grain (one row = …). Aggregations always go *up* from the grain, never down. |
| Natural keys locally | Surrogate keys equal natural keys at this scale (`customer_key = customer_id`). Production would use IDENTITY + SCD Type 2. |
| Money | `DECIMAL(10,2)` everywhere; dashboard displays US$. |
| Dates | `DATE` for calendar dates, `DATETIME2` for timestamps. `date_key` is `YYYYMMDD` as INT (e.g. 20260115) — cheap to join, easy to read. |

---

## 1. TokoRetail — OLTP source database

The system of record. The app's write endpoints are the only writer besides
seed scripts; the pipeline only **reads** it.

### 1.1 `dbo.customers` — one row per customer

| Column | Type | Key / Rules | Meaning |
|---|---|---|---|
| `customer_id` | INT IDENTITY | **PK** | Customer number (natural key) |
| `name` | NVARCHAR(100) | NOT NULL | Customer display name |
| `city` | NVARCHAR(50) | — | Billing/delivery city |
| `email` | NVARCHAR(100) | UNIQUE | Login/contact email |
| `signup_date` | DATE | NOT NULL, default today | When the customer registered |
| `segment` | NVARCHAR(30) | NOT NULL, default 'Retail' | Sales segment (Retail / Corporate / …) |

### 1.2 `dbo.products` — one row per product

| Column | Type | Key / Rules | Meaning |
|---|---|---|---|
| `product_id` | INT IDENTITY | **PK** | Product number (natural key) |
| `name` | NVARCHAR(100) | NOT NULL | Product name (e.g. *Desk*) |
| `category` | NVARCHAR(50) | — | Merchandise category |
| `unit_price` | DECIMAL(10,2) | NOT NULL, CHECK ≥ 0 | Current list price — **the app can UPDATE this** (write demo); the mart re-prices from it |

### 1.3 `dbo.orders` — one row per order (header)

| Column | Type | Key / Rules | Meaning |
|---|---|---|---|
| `order_id` | INT IDENTITY | **PK** | Order number |
| `customer_id` | INT | NOT NULL, **FK → customers** | Who ordered |
| `order_date` | DATE | NOT NULL | When the order was placed (drives `dim_date`) |
| `status` | NVARCHAR(20) | NOT NULL, default 'pending' | Lifecycle state (pending / paid / shipped…) |

### 1.4 `dbo.order_items` — one row per order **line**

| Column | Type | Key / Rules | Meaning |
|---|---|---|---|
| `order_item_id` | INT IDENTITY | **PK** | Line number — **this is the fact grain** |
| `order_id` | INT | NOT NULL, **FK → orders** | Parent order |
| `product_id` | INT | NOT NULL, **FK → products** | What was bought |
| `qty` | INT | NOT NULL, CHECK > 0 | Units on this line |

> **Grain warning (learned the hard way):** one order may buy the same
> product on **two lines** (e.g. 2× Desk + 1× Desk). `(order_id, product_id)`
> is therefore *not* unique — `order_item_id` is. Quality test 9 checks
> exactly this.

Seed volume: 12 customers · 15 products · 60 orders · 150 order lines.

---

## 2. TokoRetailDW — warehouse

### 2.1 `raw` schema — faithful copies of the OLTP tables

`raw.customers`, `raw.products`, `raw.orders`, `raw.order_items` mirror
section 1 column-for-column (no keys, no constraints — raw trusts nothing),
**plus**:

| Column | Type | Meaning |
|---|---|---|
| `_loaded_at` | DATETIME2, default UTC now | When this row was landed by the pipeline |

Raw is the **source of truth for reprocessing**: if a transform bug is found,
fix the proc and rebuild from raw — the source system is never re-queried
needlessly.

### 2.2 `stg` schema — typed, cleaned staging

| Table | Grain | Changes vs raw |
|---|---|---|
| `stg.customers` | one row per customer | `name` → `customer_name`; PK enforced; NOT NULLs applied |
| `stg.products` | one row per product | `name` → `product_name`; PK + NOT NULLs |
| `stg.orders` | one row per order | PK + NOT NULLs; types validated |
| `stg.order_items` | one row per order line | PK + NOT NULLs |

Staging exists so cleaning rules live in **one place** (the transform proc),
and mart builds stay simple.

### 2.3 `mart` schema — the star schema (what BI reads)

#### `mart.dim_date` — one row per calendar day

| Column | Type | Key | Meaning |
|---|---|---|---|
| `date_key` | INT | **PK** | `YYYYMMDD` (20260115) |
| `full_date` | DATE | — | The actual date |
| `year` / `month` / `quarter` | INT | — | Calendar parts (trend chart groups by year+month) |
| `day_name` | NVARCHAR(10) | — | e.g. *Monday* |

#### `mart.dim_customer` — one row per customer

| Column | Type | Key | Meaning |
|---|---|---|---|
| `customer_key` | INT | **PK** | = `customer_id` (natural key locally) |
| `customer_name` | NVARCHAR(100) | — | Name |
| `city` | NVARCHAR(50) | — | City |
| `segment` | NVARCHAR(30) | — | Segment |

#### `mart.dim_product` — one row per product

| Column | Type | Key | Meaning |
|---|---|---|---|
| `product_key` | INT | **PK** | = `product_id` |
| `product_name` | NVARCHAR(100) | — | Name |
| `category` | NVARCHAR(50) | — | Category |
| `unit_price` | DECIMAL(10,2) | — | Current price (re-priced by every pipeline run) |

#### `mart.fact_sales` — **grain: one row per order line**

| Column | Type | Key / Rules | Meaning |
|---|---|---|---|
| `order_line_id` | INT | **PK** | = `order_item_id` — the grain |
| `order_id` | INT | NOT NULL | Kept so `COUNT(DISTINCT order_id)` gives orders |
| `date_key` | INT | NOT NULL, **FK → dim_date** | When it was sold |
| `customer_key` | INT | NOT NULL, **FK → dim_customer** | Who bought |
| `product_key` | INT | NOT NULL, **FK → dim_product** | What |
| `qty` | INT | NOT NULL | Units on the line |
| `unit_price` | DECIMAL(10,2) | NOT NULL | Price at load time |
| `line_revenue` | DECIMAL — **computed** | `qty * unit_price` | Revenue per line; computed column = always consistent |

Standard queries: revenue = `SUM(line_revenue)`; orders =
`COUNT(DISTINCT order_id)`; units = `SUM(qty)`. Baseline: **60 / 67,948,000 / 453**.

### 2.4 `ops` schema — pipeline audit (created by `sql\08-ops-audit.sql`)

#### `ops.pipeline_runs` — one row per pipeline run

| Column | Type | Meaning |
|---|---|---|
| `run_id` | INT IDENTITY **PK** | Run number |
| `environment` | NVARCHAR(20) | `DEV` or `UAT` (from the warehouse DB name) |
| `started_at` | DATETIME2(0) | When the run began (row inserted as RUNNING) |
| `finished_at` | DATETIME2(0) | When it closed (NULL while RUNNING) |
| `status` | NVARCHAR(20) | `RUNNING` → `SUCCESS` or `FAILED` |
| `raw_orders` | INT | Orders landed (SUCCESS only) |
| `fact_rows` | INT | Fact rows built (SUCCESS only) |
| `mart_revenue` | DECIMAL(18,2) | Mart revenue after the run |
| `error_message` | NVARCHAR(400) | Failure reason (FAILED only, truncated) |

Writers: `pipeline\run-pipeline.ps1` and the app's `POST /api/pipeline/run`.
Readers: dashboard Pipeline Monitor, `GET /api/pipeline/status`,
`GET /api/health` (via `ops.vw_last_run` = latest row).

---

## 3. Key map (cross-database joins)

```
TokoRetail                          TokoRetailDW
dbo.customers.customer_id  ───────► raw.customers.customer_id ─► stg ─► mart.dim_customer.customer_key
dbo.products.product_id    ───────► raw.products.product_id   ─► stg ─► mart.dim_product.product_key
dbo.orders.order_id        ───────► raw.orders.order_id       ─► stg ─► mart.fact_sales.order_id
dbo.order_items.order_item_id ───► raw.order_items.order_item_id ─► stg ─► mart.fact_sales.order_line_id
dbo.orders.order_date      ───────► (calendar expansion)      ─────► mart.dim_date.date_key
```

Every `mart.fact_sales` key has a `REFERENCES` constraint to its dimension —
the database itself rejects orphans (quality test 7 double-checks).

---

## 4. Keeping this dictionary true

- Schema changes go through `sql\` scripts **first**, then this file, then a
  commit — in that order.
- The quality gate (`sql\09-quality-tests.sql`) encodes the contracts above
  (counts, reconciliation, grain, NULLs). If a contract changes, the gate
  changes with it.
- Baseline numbers to re-verify after any change: **60 / 67,948,000 / 453**
  (150 fact rows, 11 months, top product *Desk*).