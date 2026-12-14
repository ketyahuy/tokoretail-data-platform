/* ============================================================================
   03-transform-proc.sql — THE TRANSFORM (guide Ch. 20 §5)
   Creates mart.sp_RefreshMart: rebuilds stg + mart from raw.
   This is the "T" in ELT — all transformation lives here, in version-
   controlled SQL, instead of click-ops or code scattered across tools.
   Run AFTER 02-warehouse-setup.sql. Idempotent: safe to re-run.
   ============================================================================ */

USE TokoRetailDW;
GO

CREATE OR ALTER PROCEDURE mart.sp_RefreshMart
AS
BEGIN
    SET NOCOUNT ON;

    /* ---------- 1. STAGE: raw -> stg (typed & cleaned) ---------- */
    TRUNCATE TABLE stg.customers;
    INSERT INTO stg.customers (customer_id, customer_name, city, email, signup_date, segment)
    SELECT customer_id, name, city, email, signup_date, segment
    FROM raw.customers
    WHERE customer_id IS NOT NULL AND name IS NOT NULL;

    TRUNCATE TABLE stg.products;
    INSERT INTO stg.products (product_id, product_name, category, unit_price)
    SELECT product_id, name, category, unit_price
    FROM raw.products
    WHERE product_id IS NOT NULL AND unit_price >= 0;

    TRUNCATE TABLE stg.orders;
    INSERT INTO stg.orders (order_id, customer_id, order_date, status)
    SELECT order_id, customer_id, order_date, status
    FROM raw.orders
    WHERE order_id IS NOT NULL AND order_date IS NOT NULL;

    TRUNCATE TABLE stg.order_items;
    INSERT INTO stg.order_items (order_item_id, order_id, product_id, qty)
    SELECT order_item_id, order_id, product_id, qty
    FROM raw.order_items
    WHERE order_item_id IS NOT NULL AND qty > 0;

    /* ---------- 2. DIMENSIONS ---------- */
    -- FK-safe order: empty the fact FIRST, then the dimensions.
    -- (TRUNCATE fails on tables referenced by FK constraints, so we DELETE.)
    DELETE FROM mart.fact_sales;
    DELETE FROM mart.dim_customer;
    DELETE FROM mart.dim_product;

    -- dim_date: cover the full years present in orders (dynamic range)
    DECLARE @minDate DATE, @maxDate DATE;
    SELECT @minDate = DATEFROMPARTS(YEAR(MIN(order_date)), 1, 1),
           @maxDate = DATEFROMPARTS(YEAR(MAX(order_date)), 12, 31)
    FROM stg.orders;

    IF @minDate IS NOT NULL
    BEGIN
        DELETE FROM mart.dim_date;

        ;WITH dates AS (
            SELECT @minDate AS d
            UNION ALL
            SELECT DATEADD(DAY, 1, d) FROM dates WHERE d < @maxDate
        )
        INSERT INTO mart.dim_date (date_key, full_date, year, month, quarter, day_name)
        SELECT YEAR(d) * 10000 + MONTH(d) * 100 + DAY(d),
               d, YEAR(d), MONTH(d), DATEPART(QUARTER, d), DATENAME(WEEKDAY, d)
        FROM dates
        OPTION (MAXRECURSION 0);
    END

    -- Dimensions: natural keys are stable here, so key = source id.
    -- (Production would use IDENTITY surrogates + SCD handling — Ch. 13.)
    INSERT INTO mart.dim_customer (customer_key, customer_name, city, segment)
    SELECT customer_id, customer_name, city, segment
    FROM stg.customers;

    INSERT INTO mart.dim_product (product_key, product_name, category, unit_price)
    SELECT product_id, product_name, category, unit_price
    FROM stg.products;

    /* ---------- 3. FACT: rebuild at the declared grain ---------- */
    -- Grain: one row per order line. Every downstream consumer aggregates
    -- up from here — never down.
    INSERT INTO mart.fact_sales
        (order_line_id, order_id, date_key, customer_key, product_key, qty, unit_price)
    SELECT oi.order_item_id,
           o.order_id,
           YEAR(o.order_date) * 10000 + MONTH(o.order_date) * 100 + DAY(o.order_date),
           c.customer_id,   -- dim key = source id, so fact reads the stg id
           p.product_id,
           oi.qty,
           p.unit_price
    FROM stg.order_items oi
    JOIN stg.orders    o ON o.order_id    = oi.order_id
    JOIN stg.customers c ON c.customer_id = o.customer_id
    JOIN stg.products  p ON p.product_id  = oi.product_id;
END
GO

-- Smoke test: run it now (raw is still empty — it should complete without error)
EXEC mart.sp_RefreshMart;
PRINT 'sp_RefreshMart created and smoke-tested.';
GO