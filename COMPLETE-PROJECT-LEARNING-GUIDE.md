# TOKORETAIL — Complete Project Learning Guide

A beginner-friendly, file-by-file guide to the SQL database, ELT pipeline, ASP.NET Core app, frontend, Power BI and Azure configuration.

| Project area | What this guide explains |
| --- | --- |
| **SQL & Data Warehouse** | OLTP, RAW, STG, MART, facts, dimensions and stored procedures |
| **PowerShell** | How scripts execute SQL, copy data and orchestrate ELT |
| **ASP.NET Core** | Minimal APIs, Dapper, configuration, DTOs and endpoints |
| **Frontend** | HTML structure, CSS styling and JavaScript API calls |
| **Power BI** | PBIX reports, data modeling and DAX |
| **Azure** | Bicep, deployment, ADF linked services, datasets, pipelines and triggers |

*Prepared from the TokoRetail project walkthrough.*

## How to use this guide

For every file and concept, focus on three questions:

- **WHAT** — What does the file contain?
- **WHY** — Why does the project need it?
- **HOW** — How does it work, connect to other files, and get used?

The goal is to understand how the files work together to move retail transaction data into a warehouse and present useful business information.

> **Note:** Code samples are simplified teaching examples based on the project walkthrough, not necessarily complete copies of every source file.

---

## 1. Project structure

```text
tokoretail-project/
├── README.md
├── PROJECT-REPORT.md
├── COMPLETE-PROJECT-LEARNING-GUIDE.md   (this file)
├── sql/
│   ├── 01-oltp-setup.sql
│   ├── 02-warehouse-setup.sql
│   ├── 03-transform-proc.sql
│   ├── 04-verify.sql
│   ├── 05-adf-support.sql
│   └── BUILD-STEP-BY-STEP.md
├── pipeline/
│   ├── invoke-sqlfile.ps1
│   ├── run-pipeline.ps1
│   └── BUILD-STEP-BY-STEP.md
├── app/
│   ├── BUILD-STEP-BY-STEP.md
│   └── TokoRetailApp/
│       ├── Program.cs
│       ├── appsettings.json
│       ├── appsettings.Development.json
│       ├── TokoRetailApp.csproj
│       ├── Properties/launchSettings.json
│       └── wwwroot/{index.html, app.js, style.css}
├── powerbi/
│   ├── tokoretail-sales.pbix
│   ├── measures.dax
│   ├── README.md
│   └── BUILD-STEP-BY-STEP.md
└── azure/
    ├── main.bicep
    ├── deploy.ps1
    ├── BUILD-STEP-BY-STEP.md
    └── adf/{linked-services.json, datasets.json,
             pl-elt.json, trg-daily-0200.json, README.md}
```

| File/folder | Responsibility |
| --- | --- |
| `README.md` | Project introduction and quick-start instructions. |
| `PROJECT-REPORT.md` | Detailed technical documentation and execution notes. |
| `sql/` | Creates and manages source and warehouse databases. |
| `pipeline/` | Automates SQL execution, data copying and transformation. |
| `app/` | ASP.NET Core API and browser dashboard. |
| `powerbi/` | Power BI report and DAX/report-building guidance. |
| `azure/` | Cloud infrastructure and Azure Data Factory definitions. |

The `.md` extension means **Markdown**, a lightweight format for headings, lists and code. `README` is the quick start; `PROJECT-REPORT` is the deeper technical reference.

---

## 2. SQL files and database fundamentals

| Term | Easy meaning |
| --- | --- |
| **Database** | Container for related data and objects. |
| **Schema** | Logical namespace grouping tables and objects. |
| **Table / row / column** | Data structure / one record / one attribute. |
| **Primary key** | Uniquely identifies a row. |
| **Foreign key** | Links a row to a key in another table. |
| **Stored procedure** | SQL code saved in the database and executed by name. |
| **SQL script** | Text file containing SQL commands. |

### 2.1 — `01-oltp-setup.sql`: create the operational database

**Purpose:** Create `TokoRetail`, the operational source database, and populate sample retail transactions. **OLTP** (Online Transaction Processing) supports everyday business operations.

```sql
IF DB_ID('TokoRetail') IS NOT NULL
BEGIN
    ALTER DATABASE TokoRetail
        SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE TokoRetail;
END
GO
CREATE DATABASE TokoRetail;
GO
USE TokoRetail;
GO
```

- `DB_ID` checks whether a database exists.
- `DROP DATABASE` deletes it; `CREATE DATABASE` creates it; `USE` selects it.
- `GO` separates batches for tools such as SSMS.

Key building blocks used in the script:

- `IDENTITY(1,1)` — generates increasing integer IDs.
- `PRIMARY KEY` — uniquely identifies a row.
- `NVARCHAR` — stores Unicode text.
- `NOT NULL` — requires a value.
- `UNIQUE` — prevents duplicate non-NULL key values.
- `DEFAULT` — supplies a value when one is omitted.
- `CHECK` — enforces a rule, such as `price >= 0` or `quantity > 0`.
- `FOREIGN KEY` — enforces relationships between tables.

The script inserts sample customers and products, then generates 60 orders and multiple order lines. A recursive CTE generates the sequence; `NEWID`, `CHECKSUM`, `ABS` and modulo help vary the generated values.

```sql
;WITH n AS (
    SELECT 1 AS i
    UNION ALL
    SELECT i + 1 FROM n WHERE i < 60
)
INSERT INTO dbo.orders (customer_id, order_date, status)
SELECT ...
FROM n
OPTION (MAXRECURSION 0);
```

> **Remember:** File 01 creates the operational source of truth for customers, products and transactions.

### 2.2 — `02-warehouse-setup.sql`: create the data warehouse

**Purpose:** Create `TokoRetailDW`, a separate database designed for analytics rather than day-to-day transactions.

```sql
CREATE DATABASE TokoRetailDW;
GO
USE TokoRetailDW;
GO
CREATE SCHEMA raw;
GO
CREATE SCHEMA stg;
GO
CREATE SCHEMA mart;
GO
```

| Schema | Role |
| --- | --- |
| `raw` | Landing area with copied source records. |
| `stg` | Staging area for cleaned and prepared records. |
| `mart` | Business-friendly analytical tables for reporting. |

**MART star schema**

| Table | Role |
| --- | --- |
| `mart.dim_date` | Calendar attributes: date, year, month, quarter, weekday. |
| `mart.dim_customer` | Descriptive customer information. |
| `mart.dim_product` | Descriptive product information. |
| `mart.fact_sales` | Sales measures and keys linking to dimensions. |

```sql
CREATE TABLE mart.fact_sales (
    order_line_id INT PRIMARY KEY,
    order_id      INT NOT NULL,
    date_key      INT NOT NULL REFERENCES mart.dim_date(date_key),
    customer_key  INT NOT NULL REFERENCES mart.dim_customer(customer_key),
    product_key   INT NOT NULL REFERENCES mart.dim_product(product_key),
    qty           INT NOT NULL,
    unit_price    DECIMAL(10,2) NOT NULL,
    line_revenue  AS (qty * unit_price)
);
```

**Grain:** one row in `fact_sales` represents one order line. The `line_revenue` computed column equals quantity × unit price. File 02 prepares tables; it does not perform the full data movement.

> **Remember:** File 02 creates the RAW, STG and MART warehouse structure.

### 2.3 — `03-transform-proc.sql`: transform data

**Purpose:** Create `mart.sp_RefreshMart`, the stored procedure that transforms RAW into STG and builds the MART.

```sql
CREATE OR ALTER PROCEDURE mart.sp_RefreshMart
AS
BEGIN
    SET NOCOUNT ON;
    -- RAW to STG
    -- Rebuild dimensions
    -- Rebuild fact_sales
END
```

What the procedure does, step by step:

1. **RAW → STG:** clear staging contents and insert valid records from RAW. Checks include required IDs, names, valid prices and positive quantities.
2. **Clear MART:** remove fact rows before dimension rows, because the fact table references dimensions.
3. **Build `dim_date`:** generate calendar dates using date functions and a recursive CTE.
4. **Build dimensions:** insert cleaned customer and product descriptions.
5. **Build `fact_sales`:** join order items to orders, customers and products to create one row per order line.

```sql
INSERT INTO mart.fact_sales (...)
SELECT ...
FROM stg.order_items oi
JOIN stg.orders o      ON o.order_id    = oi.order_id
JOIN stg.customers c   ON c.customer_id = o.customer_id
JOIN stg.products p    ON p.product_id  = oi.product_id;
```

> **Important:** This procedure performs a **full rebuild**, not an incremental load. It uses the *current* product price when rebuilding historical sales, so a later price change can affect earlier calculated revenue. Production systems usually preserve transaction price history.

Run it with: `EXEC mart.sp_RefreshMart;`

> **Remember:** File 03 contains the core transformation logic.

### 2.4 — `04-verify.sql`: validate results

**Purpose:** Check that the pipeline produced complete and consistent data.

- **Row counts:** compare source table counts with corresponding RAW table counts.
- **Revenue reconciliation:** compare source revenue (calculated from order items and products) with `SUM(line_revenue)` in `fact_sales`.
- **Orphan check:** find fact rows whose date, customer or product dimension key is missing. Expected result: **zero**.

```sql
SELECT COUNT(*) AS orphan_rows
FROM mart.fact_sales f
LEFT JOIN mart.dim_date     d ON d.date_key     = f.date_key
LEFT JOIN mart.dim_customer c ON c.customer_key = f.customer_key
LEFT JOIN mart.dim_product  p ON p.product_key  = f.product_key
WHERE d.date_key     IS NULL
   OR c.customer_key IS NULL
   OR p.product_key  IS NULL;
```

The file also includes example queries for sales summary, monthly revenue and top products. A successful pipeline should be **validated, not merely assumed correct**.

### 2.5 — `05-adf-support.sql`: prepare RAW for ADF

**Purpose:** Create `raw.sp_ResetRaw`, which Azure Data Factory calls before copying fresh source records.

```sql
CREATE OR ALTER PROCEDURE raw.sp_ResetRaw
AS
BEGIN
    SET NOCOUNT ON;
    TRUNCATE TABLE raw.order_items;
    TRUNCATE TABLE raw.orders;
    TRUNCATE TABLE raw.products;
    TRUNCATE TABLE raw.customers;
END
```

`TRUNCATE` removes all rows. The order matters when relationships and foreign-key dependencies exist. The local PowerShell pipeline performs its own truncation and does not call this helper.

> **SQL order:** Run 01, 02, 03 and 05; then run the pipeline; finally run 04 to verify.

---

## 3. PowerShell automation

**PowerShell** is a command-line shell and scripting language used to execute programs, read files, connect to services and automate repetitive work. PowerShell scripts use the `.ps1` extension.

### 3.1 — `invoke-sqlfile.ps1`

**Purpose:** Execute one SQL file against SQL Server without manually opening SSMS.

| Concept | Meaning |
| --- | --- |
| `param(...)` | Declares inputs such as file path and server. |
| `$PSScriptRoot` | Directory containing the current script. |
| `Join-Path` | Combines path components safely. |
| `Get-Content -Raw` | Reads a file as one text string. |
| Split on `GO` | Separates SQL batches; `GO` is a client-side separator. |
| `SqlConnection` / `SqlCommand` | Connects to SQL Server and executes SQL. |
| `try` / `catch` / `finally` | Runs code, handles errors and performs cleanup. |

```powershell
cd pipeline
.\invoke-sqlfile.ps1 -File ..\sql\01-oltp-setup.sql

.\invoke-sqlfile.ps1 -Server ".\SQLEXPRESS" `
    -File ..\sql\04-verify.sql
```

This is a **helper script**: it runs an individual SQL file, but does not define the business transformation.

### 3.2 — `run-pipeline.ps1`

**Purpose:** Orchestrate the local ELT workflow.

1. Read parameters for SQL Server, source database and warehouse database.
2. Connect to the warehouse, which contains destination RAW tables.
3. Use helper functions such as `Invoke-Batch` (execute SQL) and `Invoke-Query` (return results).
4. Truncate and reload RAW tables by selecting from `TokoRetail`.
5. Execute `mart.sp_RefreshMart` to build STG and MART.
6. Query counts and revenue to produce a verification summary.

```powershell
cd pipeline
.\run-pipeline.ps1
```

| Script | Main job |
| --- | --- |
| `invoke-sqlfile.ps1` | Run one selected SQL script. |
| `run-pipeline.ps1` | Copy source data, transform the warehouse and report summary results. |

---

## 4. ASP.NET Core application

**ASP.NET Core** is Microsoft's framework for building web applications and APIs with C#. The browser calls the API; the API queries or updates SQL Server and returns JSON.

### 4.1 — `Program.cs`

**Purpose:** Main application entry point. It configures the Minimal API, database access, endpoints and static-file hosting.

```csharp
using Microsoft.Data.SqlClient;
using Dapper;

var builder = WebApplication.CreateBuilder(args);
var app = builder.Build();
```

- `Microsoft.Data.SqlClient` provides SQL Server connectivity.
- **Dapper** executes SQL and maps returned rows to C# objects.
- The builder prepares configuration and application services.

**Connection string**

```csharp
var connString =
    builder.Configuration.GetConnectionString("TokoRetail")
    ?? throw new InvalidOperationException(
        "Connection string 'TokoRetail' not found.");
```

The code reads a named connection string from `appsettings.json`. If missing, the application fails clearly.

**API endpoints**

| Endpoint | Purpose |
| --- | --- |
| `GET /api/health` | Basic application health response; does not prove DB connectivity. |
| `GET /api/sales/summary` | Distinct order count, revenue and units. |
| `GET /api/sales/monthly` | Revenue grouped by year and month. |
| `GET /api/sales/top` | Five highest-revenue products. |
| `GET /api/catalog` | Customer and product choices for the dashboard. |
| `POST /api/products/price` | Updates a product price in the OLTP source database. |
| `POST /api/orders` | Creates an order and order line in the source database. |
| `POST /api/pipeline/run` | Runs warehouse reload and transformation. |

**Dapper, async and DTOs**

```csharp
await using var conn = new SqlConnection(connString);
var summary =
    await conn.QueryFirstOrDefaultAsync<SalesSummary>(sql);
```

- `async`/`await` supports asynchronous operations.
- Dapper maps the first query row into a C# type.
- A **DTO** (Data Transfer Object), or `record`, carries data between application boundaries.

Parameterized SQL such as `WHERE product_id = @ProductId` helps prevent SQL injection. The price update writes to **OLTP**; analytics reads normally use **MART**.

> **Production improvement:** The order endpoint should use a transaction so the order header and line item succeed or fail together.

**Static files and start**

```csharp
app.UseDefaultFiles();
app.UseStaticFiles();
app.Run();
```

`UseDefaultFiles` serves a default page such as `index.html`. `UseStaticFiles` serves files from `wwwroot`. `Run` starts the web application. `Program.cs` also defines records for summaries, monthly sales, products, requests and pipeline results.

### 4.2 — `appsettings.json`

Stores application configuration such as the database connection string. The configuration key is named `TokoRetail`, while the example connects to database `TokoRetailDW`.

```json
{
  "ConnectionStrings": {
    "TokoRetail":
      "Server=localhost\\SQLEXPRESS;Database=TokoRetailDW;Trusted_Connection=True;TrustServerCertificate=True;"
  }
}
```

Configuration outside code makes it easier to change servers. For production, use secure secrets management or identity-based authentication.

### 4.3 — `appsettings.Development.json`

Contains development-specific settings such as logging levels. Logs record events and errors to help developers troubleshoot.

### 4.4 — `TokoRetailApp.csproj`

Defines the .NET project, target framework and NuGet dependencies.

```xml
<Project Sdk="Microsoft.NET.Sdk.Web">
  <PropertyGroup>
    <TargetFramework>net8.0</TargetFramework>
    <Nullable>enable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="Dapper" Version="2.1.100" />
    <PackageReference Include="Microsoft.Data.SqlClient"
                      Version="5.2.2" />
  </ItemGroup>
</Project>
```

**NuGet** is the .NET package manager. Dapper provides lightweight mapping; Microsoft.Data.SqlClient provides SQL Server connectivity.

### 4.5 — `Properties/launchSettings.json`

Defines local development launch profiles and addresses, such as `http://localhost:5002` and an HTTPS profile.

### 4.6 — `bin/` and `obj/`

`bin` contains compiled application output such as DLLs. `obj` contains intermediate build files and generated compiler information.

They are generated; developers normally edit source files instead.

---

## 5. Frontend files

| Technology | Responsibility |
| --- | --- |
| **HTML** | Structure and content. |
| **CSS** | Appearance, layout, spacing and animation. |
| **JavaScript** | Behavior, API requests and interactive updates. |

### 5.1 — `wwwroot/index.html`

Defines the dashboard structure: header, refresh toolbar, KPI cards, monthly trend chart, top-products table, source-write forms and footer. HTML IDs let JavaScript find and update elements.

```html
<div class="card">
  <span class="card-label">Orders</span>
  <span id="kpi-orders">–</span>
</div>
```

The page also loads **Chart.js**, a JavaScript library used to draw charts.

### 5.2 — `wwwroot/app.js`

**Purpose:** Connect the browser to the API and update the dashboard.

| Function/concept | Purpose |
| --- | --- |
| `fmtMoney` / `fmtNum` | Format numeric values. |
| `getJson(url)` | Send GET requests and parse JSON. |
| `loadSummary()` | Update orders, revenue and units. |
| `loadMonthly()` | Fetch monthly revenue and update a chart. |
| `loadTop()` | Create top-product table rows. |
| `refreshAll()` | Refresh independent dashboard data concurrently. |
| `setInterval()` | Run automatic refresh. |
| `postJson(url, body)` | Send JSON to a POST endpoint. |
| `updatePrice()` / `addOrder()` | Send changes and refresh the pipeline/dashboard. |
| `addEventListener()` | Connect button clicks to JavaScript functions. |

```javascript
async function getJson(url) {
    const res = await fetch(url);
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    return res.json();
}

async function refreshAll() {
    await Promise.all([
        loadSummary(), loadMonthly(), loadTop()
    ]);
}
```

- `fetch` sends HTTP requests.
- `Promise.all` runs independent asynchronous requests concurrently.
- `Array.map` transforms arrays.
- Event listeners react to user actions.

### 5.3 — `wwwroot/style.css`

Controls colors, fonts, responsive grid layout, cards, panels, forms, footer and animations. CSS Grid fits KPI cards to screen width. JavaScript can add a class that triggers a CSS animation.

> **Remember:** HTML is structure; CSS is presentation; JavaScript is behavior.

---

## 6. Power BI files

**Data Engineering** prepares reliable data. **Business Intelligence** uses prepared data to answer business questions through reports, charts and measures.

### 6.1 — `tokoretail-sales.pbix`

**PBIX** is the Power BI Desktop report format. Open it in Power BI Desktop. The report contains its visuals, model and configuration.

The project uses **Import mode**: Power BI imports a copy of the data. After the warehouse changes, use **Home → Refresh**.

**DirectQuery** is an alternative that queries the source as visuals need data.

### 6.2 — `measures.dax`

**DAX** means Data Analysis Expressions. It is Power BI's formula language.

| Measure | Meaning |
| --- | --- |
| Total Revenue | SUM of `fact_sales[line_revenue]`. |
| Total Orders | DISTINCTCOUNT of `fact_sales[order_id]`. |
| Total Units | SUM of `fact_sales[qty]`. |
| Average Order Value | Revenue divided by distinct orders. |
| Revenue per Unit | Revenue divided by units. |
| Lines per Order | Fact row count divided by distinct orders. |
| Revenue YTD / MTD | Year-to-date / month-to-date revenue. |
| Revenue Last Month | Revenue shifted to the previous month. |
| Revenue MoM % | Percentage change versus previous month. |
| Product Revenue Rank | Ranks products by revenue. |
| Revenue Share % | Share of selected total represented by current context. |

```dax
Total Revenue =
    SUM ( fact_sales[line_revenue] )

Total Orders =
    DISTINCTCOUNT ( fact_sales[order_id] )

Average Order Value =
    DIVIDE ( [Total Revenue], [Total Orders] )

Revenue MoM % =
    VAR _prev = [Revenue Last Month]
    RETURN DIVIDE([Total Revenue] - _prev, _prev)
```

**Important DAX concepts:** `SUM` adds values; `DISTINCTCOUNT` counts unique values; `DIVIDE` handles division by zero; `CALCULATE` changes filter context; `ALL` and `ALLSELECTED` affect filters; `RANKX` ranks values; `TOTALYTD` and `TOTALMTD` calculate time periods. Time intelligence needs a correctly configured date table.

### 6.3 — `powerbi/README.md`

Overview of connecting Power BI to SQL Server, importing the four MART tables, creating relationships, adding measures and building visuals.

### 6.4 — `BUILD-STEP-BY-STEP.md`

Detailed user-interface instructions: connect to `TokoRetailDW`, import `fact_sales` and dimensions, create one-to-many relationships, create measures, build visuals, compare against SQL results and save the report.

```text
dim_date      ──── dim_customer
     ╲                ╱
      ──► fact_sales ◄── dim_product
```

---

## 7. Azure files

**Azure** is Microsoft's cloud platform. The project contains infrastructure and Azure Data Factory definitions intended to reproduce the local data workflow in the cloud. The resources are defined but **not yet deployed** to a subscription.

| Concept | Meaning |
| --- | --- |
| **Azure SQL Database** | Managed cloud relational database. |
| **Data Lake Storage Gen2** | Cloud storage with hierarchical namespace. |
| **Azure Data Factory** | Cloud data integration and pipeline orchestration. |
| **Resource Group** | Container for related Azure resources. |
| **Managed Identity** | Azure-managed identity for service authentication. |

### 7.1 — `main.bicep`

**Purpose:** Define cloud infrastructure as code. Parameters provide region, naming prefix and SQL administrator settings; variables define reusable resource names. The template defines SQL Server and databases, a firewall rule, a storage account, Data Factory and deployment outputs.

> **Caution:** Creating a managed identity does not automatically grant database permissions. The ADF connection definitions must also be configured with suitable authentication. The broad Azure-services firewall rule is a demo choice, not a complete production network-security design.

### 7.2 — `deploy.ps1`

Automates deployment with Azure CLI: check CLI, sign in, collect an administrator password, create a Resource Group, deploy Bicep and display outputs.

```powershell
az login
az group create --name rg-tokoretail --location southeastasia
az deployment group create ...
```

Review Azure naming rules and secret handling before deployment. The script temporarily converts secure password input into plaintext for deployment arguments; production deployments should use stronger secret management.

### 7.3 — `linked-services.json`

Defines ADF connections to the source OLTP database and destination warehouse. A **Linked Service** is similar to an application connection string. The file defines `ls_azure_sql_oltp` and `ls_azure_sql_dw`. Placeholder values such as `REPLACE_ME` must be configured.

### 7.4 — `datasets.json`

Defines the source and destination data structures used by ADF. Parameterized datasets `ds_oltp_table` and `ds_raw_table` can represent customers, products, orders or order_items.

### 7.5 — `pl-elt.json`

Defines the cloud ELT pipeline `pl_elt` with three activities:

1. **sp_reset_raw** — Execute `raw.sp_ResetRaw` to clear landing tables.
2. **copy_tables_to_raw** — A ForEach activity copies customers, products, orders and order_items. The described configuration allows up to four copies concurrently.
3. **sp_refresh_mart** — Execute `mart.sp_RefreshMart` after the copy activity succeeds.

This is the cloud orchestration counterpart to `run-pipeline.ps1`. Both land source data in RAW and refresh STG and MART.

### 7.6 — `trg-daily-0200.json`

Defines a daily schedule trigger intended for 02:00 Singapore time. Import, attach and activate the trigger in ADF, and validate the timezone configuration.

### 7.7 — `azure/adf/README.md`

Explains the ADF setup sequence: deploy resources, configure linked services and datasets, import the pipeline, debug-run it and configure the schedule trigger.

---

## 8. Complete end-to-end data flow

```text
Retail transaction
        |
        v
TokoRetail (OLTP source)
        |
        v
Extract and load
        |
        v
TokoRetailDW.raw
        |
        v
TokoRetailDW.stg
        |
        v
TokoRetailDW.mart
        |
        +--------------------+
        |                    |
        v                    v
ASP.NET Core API        Power BI
        |                    |
        v                    v
Browser dashboard       BI report
```

A customer purchase is stored in the operational database. The pipeline copies source records into RAW. A stored procedure cleans and prepares STG and builds the MART. Verification checks the result. The API and Power BI consume MART. Azure Data Factory is the cloud alternative to local PowerShell orchestration.

---

## 9. Run the project locally

| Software | Purpose |
| --- | --- |
| SQL Server Express | Local database engine. |
| SQL Server Management Studio | Manage databases and run SQL. |
| .NET 8 SDK | Build and run ASP.NET Core. |
| PowerShell | Run automation scripts. |
| VS Code | Read and edit files. |
| Power BI Desktop | Open and refresh PBIX. |
| Azure CLI | Optional; used for cloud deployment. |

**Create databases and procedures**

```powershell
cd pipeline
.\invoke-sqlfile.ps1 -File ..\sql\01-oltp-setup.sql
.\invoke-sqlfile.ps1 -File ..\sql\02-warehouse-setup.sql
.\invoke-sqlfile.ps1 -File ..\sql\03-transform-proc.sql
.\invoke-sqlfile.ps1 -File ..\sql\05-adf-support.sql
```

**Run and verify the pipeline**

```powershell
.\run-pipeline.ps1
.\invoke-sqlfile.ps1 -File ..\sql\04-verify.sql
```

**Run the web application**

```powershell
cd ..\app\TokoRetailApp
dotnet restore
dotnet run --no-launch-profile --urls http://localhost:5002
```

Open `http://localhost:5002` in a browser. Ensure the configured SQL Server instance and connection string match your installation.

**Open Power BI**

Open `powerbi/tokoretail-sales.pbix` in Power BI Desktop. Refresh the imported model after the pipeline runs.

**Azure deployment**

```powershell
cd azure
.\deploy.ps1
```

Azure deployment requires a subscription and authentication. Deploying infrastructure alone does not complete ADF setup; linked services, datasets, pipeline and trigger still need configuration and testing.

---

## 10. Documented baseline results

The project walkthrough documented this sample baseline. Generated sample transactions can vary after a fresh setup.

| Metric | Documented baseline |
| --- | --- |
| Customers | 12 |
| Products | 15 |
| Orders | 60 |
| Order lines / fact rows | 150 |
| Total revenue | 67,948,000 (demo display formatting) |
| Total units | 453 |
| Orphan fact records | 0 |
| Revenue reconciliation | MATCH |

---

## 11. Technical glossary

| Term | Easy explanation |
| --- | --- |
| **OLTP** | Database workload for day-to-day transactions. |
| **OLAP** | Workload focused on analyzing data. |
| **ETL / ELT** | Extract, Transform, Load / Extract, Load, Transform. |
| **Data Warehouse** | Centralized data store organized for analytics. |
| **Data Lake** | Storage for raw and varied data types. |
| **RAW / STG / MART** | Landing / preparation / reporting layers. |
| **Fact Table** | Stores measurable business events. |
| **Dimension Table** | Stores descriptive context for facts. |
| **Star Schema** | Fact table connected to dimensions. |
| **Grain** | What one row in a fact table represents. |
| **CTE** | Named query result used by a statement. |
| **Stored Procedure** | Saved SQL logic executed by name. |
| **Transaction** | Group of database operations treated as a unit. |
| **API / REST** | Application interface / common HTTP API design style. |
| **JSON** | Structured data exchange format. |
| **DTO** | Object used to transfer data. |
| **Dapper** | Lightweight .NET SQL and mapping library. |
| **DAX** | Power BI calculation language. |
| **Bicep** | Azure Infrastructure as Code language. |
| **Linked Service** | ADF connection definition. |
| **Dataset** | ADF definition of data used by an activity. |
| **ForEach** | ADF activity that repeats work over a collection. |
| **Trigger** | Starts a pipeline based on a schedule or event. |

---

## 12. Technical interview questions

**Database and SQL**

1. What is the difference between OLTP and OLAP?
2. Why is there a separate warehouse database?
3. What are primary keys and foreign keys?
4. What is normalization?
5. What is a star schema?
6. What is the difference between fact and dimension tables?
7. What does grain mean?
8. What is a stored procedure and a CTE?
9. Why does deletion order matter when foreign keys exist?

**Data Engineering**

10. What is ETL versus ELT?
11. Why does this project use ELT?
12. What are RAW, STG and MART?
13. What are data validation and reconciliation?
14. What is an orphan record?
15. What is a full load versus incremental load?
16. How would you preserve historical product prices?

**ASP.NET Core and frontend**

17. What is ASP.NET Core Minimal API?
18. What is GET versus POST?
19. What are Dapper and DTOs?
20. Why use async/await?
21. What is a connection string?
22. How do parameterized queries help prevent SQL injection?
23. How do HTML, CSS and JavaScript work together?
24. How does fetch communicate with an API?
25. Why use Promise.all?

**Azure and Power BI**

26. What is Azure Data Factory?
27. What are Linked Services, Datasets, Pipelines and Triggers?
28. What is Infrastructure as Code and Bicep?
29. What is Import versus DirectQuery?
30. What is DAX?
31. What does CALCULATE do?
32. Why should Power BI use a warehouse model?

---

## 13. Recommended study order

1. **Understand the architecture:** source database, warehouse, pipeline, API and reports.
2. **Study SQL files:** 01, 02, 03, 05, then 04. Run them in a safe local environment.
3. **Study PowerShell:** understand individual SQL execution and ELT orchestration.
4. **Study Program.cs:** trace each endpoint to SQL and the DTO it returns.
5. **Study the frontend:** follow a KPI from HTML element to JavaScript request to API response.
6. **Study Power BI:** inspect relationships and understand each DAX measure.
7. **Study Azure:** learn Bicep, linked services, datasets, pipeline activities and triggers.
8. **Practice explaining the end-to-end data flow without reading the guide.**

---

> **Final takeaway:** TokoRetail demonstrates an end-to-end retail data platform. SQL Server stores transactions and analytical data; PowerShell or Azure Data Factory orchestrates ELT; ASP.NET Core exposes APIs and serves a dashboard; Power BI provides business reporting.