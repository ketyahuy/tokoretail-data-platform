using Microsoft.Data.SqlClient;
using Dapper;

var builder = WebApplication.CreateBuilder(args);
var app = builder.Build();

// Read the connection string from appsettings.json (config separated from code)
var connString = builder.Configuration.GetConnectionString("TokoRetail")
    ?? throw new InvalidOperationException("Connection string 'TokoRetail' not found.");

// Environment-aware database names (dev vs UAT — see docs\ENVIRONMENTS.md).
// The warehouse name lives in the connection string; the OLTP name is a
// separate key because the app writes cross-database. Database names cannot
// be passed as SQL parameters, so validate strictly, then interpolate.
var oltpDb = builder.Configuration["Pipeline:OltpDatabase"] ?? "TokoRetail";
if (!System.Text.RegularExpressions.Regex.IsMatch(oltpDb, "^[A-Za-z0-9_]+$"))
    throw new InvalidOperationException("Pipeline:OltpDatabase contains invalid characters.");

// Environment label for the audit table (ops.pipeline_runs): the UAT
// warehouse name ends in _UAT — same heuristic as pipeline\run-pipeline.ps1.
var whCatalog = new SqlConnectionStringBuilder(connString).InitialCatalog;
var envName = whCatalog.EndsWith("_UAT", StringComparison.OrdinalIgnoreCase) ? "UAT" : "DEV";

// Health check — handy for demos and monitoring. Includes the LAST pipeline
// run (ops.pipeline_runs) so "is the data fresh?" has an answer. Graceful:
// if the audit table is missing (sql\08-ops-audit.sql not run yet), health
// still returns ok with lastRun = null.
app.MapGet("/api/health", async () =>
{
    PipelineRun? lastRun = null;
    try
    {
        await using var conn = new SqlConnection(connString);
        lastRun = await conn.QueryFirstOrDefaultAsync<PipelineRun>(@"
            SELECT TOP 1 run_id AS RunId, environment AS Environment,
                         started_at AS StartedAt, finished_at AS FinishedAt,
                         status AS Status, raw_orders AS RawOrders,
                         fact_rows AS FactRows, mart_revenue AS MartRevenue,
                         error_message AS ErrorMessage
            FROM ops.vw_last_run;");
    }
    catch (SqlException) { /* audit table missing — health stays ok */ }
    return Results.Ok(new
    {
        status = "ok",
        time = DateTime.UtcNow,
        environment = app.Environment.EnvironmentName,
        oltpDatabase = oltpDb,
        lastRun
    });
});

// Endpoint 1: sales summary (KPI cards) — reads the MART (star schema, Ch. 20)
app.MapGet("/api/sales/summary", async () =>
{
    await using var conn = new SqlConnection(connString);
    var sql = $@"
        SELECT COUNT(DISTINCT order_id)       AS Orders,
               ISNULL(SUM(line_revenue), 0)   AS Revenue,
               ISNULL(SUM(qty), 0)            AS Units
        FROM mart.fact_sales;";
    var summary = await conn.QueryFirstOrDefaultAsync<SalesSummary>(sql);
    return Results.Ok(summary);
});

// Endpoint 2: revenue by month (trend chart)
app.MapGet("/api/sales/monthly", async () =>
{
    await using var conn = new SqlConnection(connString);
    var sql = $@"
        SELECT d.year, d.month, SUM(fs.line_revenue) AS Revenue
        FROM mart.fact_sales fs
        JOIN mart.dim_date d ON d.date_key = fs.date_key
        GROUP BY d.year, d.month
        ORDER BY d.year, d.month;";
    var rows = await conn.QueryAsync<MonthlySales>(sql);
    return Results.Ok(rows);
});

// Endpoint 3: top products (best sellers)
app.MapGet("/api/sales/top", async () =>
{
    await using var conn = new SqlConnection(connString);
    var sql = $@"
        SELECT TOP 5 p.product_name  AS Product,
               SUM(fs.line_revenue)  AS Revenue,
               SUM(fs.qty)           AS Units
        FROM mart.fact_sales fs
        JOIN mart.dim_product p ON p.product_key = fs.product_key
        GROUP BY p.product_name
        ORDER BY Revenue DESC;";
    var rows = await conn.QueryAsync<TopProduct>(sql);
    return Results.Ok(rows);
});

// ================= SOURCE-SYSTEM WRITE PATH (the demo half) =================
// The endpoints above only READ the mart. The ones below write to the OLTP
// SOURCE database and run the real ELT pipeline, so a typed value flows
// through the whole chain: OLTP -> raw -> stg -> mart -> API -> dashboard.

// Catalog for the write-form dropdowns. Read from the MART dims (not OLTP)
// to keep the "analytics reads only the mart" rule; dim keys = source ids,
// so the same ids are valid for writing back to OLTP.
app.MapGet("/api/catalog", async () =>
{
    await using var conn = new SqlConnection(connString);
    const string sqlCustomers = @"
        SELECT customer_key AS Id, customer_name AS Name
        FROM mart.dim_customer ORDER BY customer_name;";
    const string sqlProducts = @"
        SELECT product_key AS Id, product_name AS Name, unit_price AS UnitPrice
        FROM mart.dim_product ORDER BY product_name;";
    var customers = await conn.QueryAsync<CatalogCustomer>(sqlCustomers);
    var products = await conn.QueryAsync<CatalogProduct>(sqlProducts);
    return Results.Ok(new { customers, products });
});

// Write 1: update a product's unit price in the OLTP source.
// sp_RefreshMart re-prices EVERY fact row of that product from the catalog,
// so one UPDATE here changes revenue across the whole mart.
app.MapPost("/api/products/price", async (PriceUpdateRequest req) =>
{
    if (req.UnitPrice < 0)
        return Results.BadRequest(new { error = "unitPrice must be >= 0" });

    await using var conn = new SqlConnection(connString);
    try
    {
        // Writes go through a stored procedure (sql\06-write-procs.sql):
        // validation and referential checks live in the database — the app
        // is a thin door, and the prod login gets EXECUTE only
        // (sql\07-security.sql).
        var sql = $@"
            EXEC [{oltpDb}].dbo.sp_UpdateProductPrice
                 @ProductId = @ProductId,
                 @UnitPrice = @UnitPrice;";
        var rows = await conn.ExecuteScalarAsync<int>(sql, req);
        if (rows == 0)
            return Results.NotFound(new { error = $"product {req.ProductId} not found in OLTP" });
        return Results.Ok(new { ok = true, rowsUpdated = rows });
    }
    catch (SqlException ex)
    {
        return Results.BadRequest(new { error = ex.Message });
    }
});

// Write 2: add a new order (header + one line item) to the OLTP source.
// order_items stores qty only — the price is resolved from the catalog at
// transform time, exactly like the real schema (01-oltp-setup.sql).
app.MapPost("/api/orders", async (NewOrderRequest req) =>
{
    if (req.Qty <= 0)
        return Results.BadRequest(new { error = "qty must be > 0" });

    await using var conn = new SqlConnection(connString);
    try
    {
        // Same pattern: header + line item in ONE transactional stored
        // procedure, with validation and referential checks inside.
        var sql = $@"
            EXEC [{oltpDb}].dbo.sp_AddOrder
                 @CustomerId = @CustomerId,
                 @ProductId  = @ProductId,
                 @Qty        = @Qty;";
        var r = await conn.QueryFirstAsync<OrderInsertResult>(sql, req);
        return Results.Ok(new
        {
            ok = true,
            orderId = r.OrderId,
            orderItemId = r.OrderItemId,
            message = $"Order #{r.OrderId} written to OLTP source"
        });
    }
    catch (SqlException ex)
    {
        return Results.BadRequest(new { error = ex.Message });
    }
});

// Run the REAL ELT pipeline — the exact steps of pipeline\run-pipeline.ps1:
// [1] extract + land (cross-db INSERT OLTP -> raw, truncate-load in a txn)
// [2] transform (EXEC mart.sp_RefreshMart rebuilds stg + mart)
// [3] verify (row counts + totals returned so the UI can show the flow)
app.MapPost("/api/pipeline/run", async () =>
{
    await using var conn = new SqlConnection(connString);

    // [0] AUDIT: record this run (RUNNING) in ops.pipeline_runs, so the
    // dashboard's Pipeline monitor and /api/health can answer "when did the
    // pipeline last run?". Graceful: if the audit table is missing (run
    // sql\08-ops-audit.sql to create it), the pipeline still runs.
    int? runId = null;
    try
    {
        runId = await conn.ExecuteScalarAsync<int>($@"
            INSERT INTO ops.pipeline_runs (environment, started_at, status)
            VALUES (N'{envName}', SYSUTCDATETIME(), N'RUNNING');
            SELECT CAST(SCOPE_IDENTITY() AS INT);");
    }
    catch (SqlException) { /* audit table missing — keep going */ }

    var sql = $@"
        BEGIN TRANSACTION;
        TRUNCATE TABLE raw.customers;
        INSERT INTO raw.customers (customer_id, name, city, email, signup_date, segment)
        SELECT customer_id, name, city, email, signup_date, segment FROM [{oltpDb}].dbo.customers;

        TRUNCATE TABLE raw.products;
        INSERT INTO raw.products (product_id, name, category, unit_price)
        SELECT product_id, name, category, unit_price FROM [{oltpDb}].dbo.products;

        TRUNCATE TABLE raw.orders;
        INSERT INTO raw.orders (order_id, customer_id, order_date, status)
        SELECT order_id, customer_id, order_date, status FROM [{oltpDb}].dbo.orders;

        TRUNCATE TABLE raw.order_items;
        INSERT INTO raw.order_items (order_item_id, order_id, product_id, qty)
        SELECT order_item_id, order_id, product_id, qty FROM [{oltpDb}].dbo.order_items;
        COMMIT TRANSACTION;

        EXEC mart.sp_RefreshMart;

        SELECT (SELECT COUNT(*) FROM raw.orders)                          AS RawOrders,
               (SELECT COUNT(*) FROM raw.order_items)                     AS RawOrderItems,
               (SELECT COUNT(*) FROM mart.fact_sales)                     AS FactRows,
               ISNULL((SELECT SUM(line_revenue) FROM mart.fact_sales), 0) AS MartRevenue,
               (SELECT COUNT(DISTINCT d.year * 100 + d.month)
                FROM mart.fact_sales f
                JOIN mart.dim_date d ON d.date_key = f.date_key)          AS MonthsCovered;";
    try
    {
        var result = await conn.QueryFirstAsync<PipelineResult>(sql);

        // Close the audit row: SUCCESS + the key counts
        if (runId is not null)
        {
            await conn.ExecuteAsync(@"
                UPDATE ops.pipeline_runs
                   SET finished_at = SYSUTCDATETIME(), status = N'SUCCESS',
                       raw_orders = @RawOrders, fact_rows = @FactRows,
                       mart_revenue = @MartRevenue
                 WHERE run_id = @RunId;",
                new { RunId = runId.Value, result.RawOrders, result.FactRows, result.MartRevenue });
        }
        return Results.Ok(result);
    }
    catch (SqlException ex)
    {
        // Close the audit row: FAILED + the error (truncated to column size).
        // Uses a FRESH connection: the failed batch may have left an open
        // transaction on `conn`, which would swallow this UPDATE on dispose.
        if (runId is not null)
        {
            try
            {
                await using var auditConn = new SqlConnection(connString);
                var msg = ex.Message.Length > 400 ? ex.Message[..400] : ex.Message;
                await auditConn.ExecuteAsync(@"
                    UPDATE ops.pipeline_runs
                       SET finished_at = SYSUTCDATETIME(), status = N'FAILED',
                           error_message = @Msg
                     WHERE run_id = @RunId;",
                    new { RunId = runId.Value, Msg = msg });
            }
            catch (SqlException) { /* audit is best-effort — never mask the real error */ }
        }
        return Results.BadRequest(new { error = ex.Message });
    }
});

// Pipeline monitor: the last 5 runs from the audit table — the SAME table
// pipeline\run-pipeline.ps1 writes to, so dashboard runs and local runs
// appear in one history. auditReady = false means sql\08-ops-audit.sql
// has not been run yet (the frontend shows a hint instead of a table).
app.MapGet("/api/pipeline/status", async () =>
{
    await using var conn = new SqlConnection(connString);
    try
    {
        var rows = await conn.QueryAsync<PipelineRun>(@"
            SELECT TOP 5 run_id AS RunId, environment AS Environment,
                         started_at AS StartedAt, finished_at AS FinishedAt,
                         status AS Status, raw_orders AS RawOrders,
                         fact_rows AS FactRows, mart_revenue AS MartRevenue,
                         error_message AS ErrorMessage
            FROM ops.pipeline_runs
            ORDER BY run_id DESC;");
        return Results.Ok(new { auditReady = true, runs = rows });
    }
    catch (SqlException)
    {
        return Results.Ok(new { auditReady = false, runs = Array.Empty<PipelineRun>() });
    }
});

// Serve the frontend from wwwroot
app.UseDefaultFiles();   // serves wwwroot/index.html at "/"
app.UseStaticFiles();    // serves wwwroot/app.js, style.css, etc.

app.Run();

// Data models (DTOs) — Dapper maps SQL columns to these by name
record SalesSummary(int Orders, decimal Revenue, int Units);
record MonthlySales(int Year, int Month, decimal Revenue);
record TopProduct(string Product, decimal Revenue, int Units);
record CatalogCustomer(int Id, string Name);
record CatalogProduct(int Id, string Name, decimal UnitPrice);
record PriceUpdateRequest(int ProductId, decimal UnitPrice);
record NewOrderRequest(int CustomerId, int ProductId, int Qty);
record OrderInsertResult(int OrderId, int OrderItemId);
record PipelineResult(int RawOrders, int RawOrderItems, int FactRows, decimal MartRevenue, int MonthsCovered);
record PipelineRun(int RunId, string Environment, DateTime StartedAt, DateTime? FinishedAt,
                   string Status, int? RawOrders, int? FactRows, decimal? MartRevenue, string? ErrorMessage);