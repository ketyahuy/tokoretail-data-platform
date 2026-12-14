/* ============================================================================
   04-verify.sql — PIPELINE VERIFICATION (guide Ch. 20 §6)
   Run after the pipeline to prove the mart is correct.
   Four checks: row counts, single-source-of-truth totals, orphan keys,
   plus the three sample queries the app and Power BI will run.
   ============================================================================ */

USE TokoRetailDW;
GO

/* ---------- Check 1: row counts — warehouse raw vs OLTP source ---------- */
SELECT 'raw.customers'  AS tbl,
       (SELECT COUNT(*) FROM raw.customers)  AS warehouse_rows,
       (SELECT COUNT(*) FROM TokoRetail.dbo.customers)  AS source_rows
UNION ALL
SELECT 'raw.products',
       (SELECT COUNT(*) FROM raw.products),
       (SELECT COUNT(*) FROM TokoRetail.dbo.products)
UNION ALL
SELECT 'raw.orders',
       (SELECT COUNT(*) FROM raw.orders),
       (SELECT COUNT(*) FROM TokoRetail.dbo.orders)
UNION ALL
SELECT 'raw.order_items',
       (SELECT COUNT(*) FROM raw.order_items),
       (SELECT COUNT(*) FROM TokoRetail.dbo.order_items);
GO

/* ---------- Check 2: single source of truth — mart total vs OLTP total ---------- */
SELECT
    (SELECT SUM(oi.qty * p.unit_price)
     FROM TokoRetail.dbo.order_items oi
     JOIN TokoRetail.dbo.orders   o ON o.order_id   = oi.order_id
     JOIN TokoRetail.dbo.products p ON p.product_id = oi.product_id
    ) AS source_revenue,
    (SELECT SUM(line_revenue) FROM mart.fact_sales) AS mart_revenue,
    CASE WHEN (SELECT SUM(line_revenue) FROM mart.fact_sales) =
              (SELECT SUM(oi.qty * p.unit_price)
               FROM TokoRetail.dbo.order_items oi
               JOIN TokoRetail.dbo.orders   o ON o.order_id   = oi.order_id
               JOIN TokoRetail.dbo.products p ON p.product_id = oi.product_id)
         THEN 'MATCH ✓' ELSE 'MISMATCH ✗' END AS verdict;
GO

/* ---------- Check 3: orphan keys — every fact row has valid keys ---------- */
SELECT COUNT(*) AS orphan_rows   -- must be 0
FROM mart.fact_sales f
LEFT JOIN mart.dim_date     d ON d.date_key     = f.date_key
LEFT JOIN mart.dim_customer c ON c.customer_key = f.customer_key
LEFT JOIN mart.dim_product  p ON p.product_key  = f.product_key
WHERE d.date_key IS NULL OR c.customer_key IS NULL OR p.product_key IS NULL;
GO

/* ---------- The three consumer queries (app + Power BI run exactly these) ---------- */

-- Summary (KPI cards)
SELECT COUNT(DISTINCT order_id) AS Orders,
       SUM(line_revenue)        AS Revenue,
       SUM(qty)                 AS Units
FROM mart.fact_sales;

-- Revenue by month (trend chart)
SELECT d.year, d.month, SUM(fs.line_revenue) AS Revenue
FROM mart.fact_sales fs
JOIN mart.dim_date d ON d.date_key = fs.date_key
GROUP BY d.year, d.month
ORDER BY d.year, d.month;

-- Top 5 products (bar chart / table)
SELECT TOP 5 p.product_name AS Product,
       SUM(fs.line_revenue) AS Revenue,
       SUM(fs.qty)          AS Units
FROM mart.fact_sales fs
JOIN mart.dim_product p ON p.product_key = fs.product_key
GROUP BY p.product_name
ORDER BY Revenue DESC;
GO