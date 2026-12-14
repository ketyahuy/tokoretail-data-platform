using Microsoft.Data.SqlClient;
using Dapper;

var builder = WebApplication.CreateBuilder(args);
var app = builder.Build();

// Read the connection string from appsettings.json (config separated from code)
var connString = builder.Configuration.GetConnectionString("TokoRetail")
    ?? throw new InvalidOperationException("Connection string 'TokoRetail' not found.");

// Health check — handy for demos and monitoring
app.MapGet("/api/health", () => Results.Ok(new { status = "ok", time = DateTime.UtcNow }));

// Endpoint 1: sales summary (KPI cards) — reads the MART (star schema, Ch. 20)
app.MapGet("/api/sales/summary", async () =>
{
    await using var conn = new SqlConnection(connString);
    const string sql = @"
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
    const string sql = @"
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
    const string sql = @"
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
        const string sql = @"
            UPDATE [TokoRetail].dbo.products
               SET unit_price = @UnitPrice
             WHERE product_id = @ProductId;
            SELECT @@ROWCOUNT;";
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
        const string sql = @"
            DECLARE @orderId INT, @itemId INT;
            INSERT INTO [TokoRetail].dbo.orders (customer_id, order_date, status)
            VALUES (@CustomerId, CAST(GETDATE() AS DATE), 'completed');
            SET @orderId = SCOPE_IDENTITY();

            INSERT INTO [TokoRetail].dbo.order_items (order_id, product_id, qty)
            VALUES (@orderId, @ProductId, @Qty);
            SET @itemId = SCOPE_IDENTITY();

            SELECT @orderId AS OrderId, @itemId AS OrderItemId;";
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
    const string sql = @"
        BEGIN TRANSACTION;
        TRUNCATE TABLE raw.customers;
        INSERT INTO raw.customers (customer_id, name, city, email, signup_date, segment)
        SELECT customer_id, name, city, email, signup_date, segment FROM [TokoRetail].dbo.customers;

        TRUNCATE TABLE raw.products;
        INSERT INTO raw.products (product_id, name, category, unit_price)
        SELECT product_id, name, category, unit_price FROM [TokoRetail].dbo.products;

        TRUNCATE TABLE raw.orders;
        INSERT INTO raw.orders (order_id, customer_id, order_date, status)
        SELECT order_id, customer_id, order_date, status FROM [TokoRetail].dbo.orders;

        TRUNCATE TABLE raw.order_items;
        INSERT INTO raw.order_items (order_item_id, order_id, product_id, qty)
        SELECT order_item_id, order_id, product_id, qty FROM [TokoRetail].dbo.order_items;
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
        return Results.Ok(result);
    }
    catch (SqlException ex)
    {
        return Results.BadRequest(new { error = ex.Message });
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