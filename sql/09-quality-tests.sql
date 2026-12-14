/* =====================================================================
   09-quality-tests.sql — Data quality gate (run AFTER the pipeline)
   ---------------------------------------------------------------------
   WHAT: 11 automated checks, each returning PASS/FAIL + a detail value:
     1-4   row counts: raw = source (customers/products/orders/items)
     5     revenue reconciliation: source = mart
     6     units reconciliation:   source = mart
     7     orphan keys: fact -> dims must be 0
     8     no NULL keys or measures in fact_sales
     9     no duplicate order lines (order_line_id — the fact grain)
     10    value sanity: qty > 0 and line_revenue >= 0
     11    mart not empty

   WHY: a quality GATE, not a quality wish. pipeline\test-all.ps1 runs
   this and fails (exit code 1) if any check fails — the same idea as a
   CI test suite, applied to data.

   The source database name is a VARIABLE (@src) injected via dynamic
   SQL, because database names cannot be SQL parameters. For UAT set
   @src = N'TokoRetail_UAT' (test-all.ps1 -Uat does this for you).

   BUILD NOTE (a real T-SQL gotcha): the dynamic SQL is assembled with
   SET @sql += chunks, NOT one giant literal expression. A chain of
   literals (+ variable + literal ...) is typed nvarchar(4000) by SQL
   Server and SILENTLY TRUNCATES at 4000 characters; += onto an
   nvarchar(max) variable keeps the full text.

   Output: a full report table + a verdict row (QualityGate = PASS/FAIL).
   Idempotent: read-only, safe to re-run. Run AFTER 02 + the pipeline.
   ===================================================================== */
USE [TokoRetailDW];
GO

IF OBJECT_ID('tempdb..#quality_results') IS NOT NULL
    DROP TABLE #quality_results;
CREATE TABLE #quality_results (
    TestNo   INT           NOT NULL,
    TestName NVARCHAR(120) NOT NULL,
    Result   NVARCHAR(10)  NOT NULL,
    Detail   NVARCHAR(200) NOT NULL
);
GO

DECLARE @src sysname       = N'TokoRetail';   -- UAT: N'TokoRetail_UAT'
DECLARE @q   nvarchar(128) = QUOTENAME(@src);
DECLARE @sql nvarchar(max) = N'';

SET @sql += N'INSERT INTO #quality_results ';

-- Tests 1-4: row counts, raw layer vs OLTP source
SET @sql += N'SELECT  1, N''Row counts: customers (raw = source)'',
  CASE WHEN r.c = s.c THEN N''PASS'' ELSE N''FAIL'' END,
  N''raw='' + CAST(r.c AS nvarchar(20)) + N'', source='' + CAST(s.c AS nvarchar(20))
  FROM (SELECT COUNT(*) AS c FROM raw.customers) r
  CROSS JOIN (SELECT COUNT(*) AS c FROM ' + @q + N'.dbo.customers) s ';
SET @sql += N'UNION ALL SELECT  2, N''Row counts: products (raw = source)'',
  CASE WHEN r.c = s.c THEN N''PASS'' ELSE N''FAIL'' END,
  N''raw='' + CAST(r.c AS nvarchar(20)) + N'', source='' + CAST(s.c AS nvarchar(20))
  FROM (SELECT COUNT(*) AS c FROM raw.products) r
  CROSS JOIN (SELECT COUNT(*) AS c FROM ' + @q + N'.dbo.products) s ';
SET @sql += N'UNION ALL SELECT  3, N''Row counts: orders (raw = source)'',
  CASE WHEN r.c = s.c THEN N''PASS'' ELSE N''FAIL'' END,
  N''raw='' + CAST(r.c AS nvarchar(20)) + N'', source='' + CAST(s.c AS nvarchar(20))
  FROM (SELECT COUNT(*) AS c FROM raw.orders) r
  CROSS JOIN (SELECT COUNT(*) AS c FROM ' + @q + N'.dbo.orders) s ';
SET @sql += N'UNION ALL SELECT  4, N''Row counts: order_items (raw = source)'',
  CASE WHEN r.c = s.c THEN N''PASS'' ELSE N''FAIL'' END,
  N''raw='' + CAST(r.c AS nvarchar(20)) + N'', source='' + CAST(s.c AS nvarchar(20))
  FROM (SELECT COUNT(*) AS c FROM raw.order_items) r
  CROSS JOIN (SELECT COUNT(*) AS c FROM ' + @q + N'.dbo.order_items) s ';

-- Tests 5-6: totals reconciliation (source computes revenue the same way
-- the mart does: qty x current catalog price)
SET @sql += N'UNION ALL SELECT  5, N''Revenue reconciliation (source = mart)'',
  CASE WHEN s.rev = m.rev THEN N''PASS'' ELSE N''FAIL'' END,
  N''source='' + CAST(s.rev AS nvarchar(30)) + N'', mart='' + CAST(m.rev AS nvarchar(30))
  FROM (SELECT ISNULL(SUM(oi.qty * p.unit_price), 0) AS rev
          FROM ' + @q + N'.dbo.order_items oi
          JOIN ' + @q + N'.dbo.products p ON p.product_id = oi.product_id) s
  CROSS JOIN (SELECT ISNULL(SUM(line_revenue), 0) AS rev FROM mart.fact_sales) m ';
SET @sql += N'UNION ALL SELECT  6, N''Units reconciliation (source = mart)'',
  CASE WHEN s.u = m.u THEN N''PASS'' ELSE N''FAIL'' END,
  N''source='' + CAST(s.u AS nvarchar(20)) + N'', mart='' + CAST(m.u AS nvarchar(20))
  FROM (SELECT ISNULL(SUM(qty), 0) AS u FROM ' + @q + N'.dbo.order_items) s
  CROSS JOIN (SELECT ISNULL(SUM(qty), 0) AS u FROM mart.fact_sales) m ';

-- Tests 7-11: warehouse-internal integrity
SET @sql += N'UNION ALL SELECT  7, N''Orphan keys (fact -> dims = 0)'',
  CASE WHEN n.c = 0 THEN N''PASS'' ELSE N''FAIL'' END,
  N''orphan_rows='' + CAST(n.c AS nvarchar(20))
  FROM (SELECT COUNT(*) AS c
          FROM mart.fact_sales f
          LEFT JOIN mart.dim_date     d ON d.date_key     = f.date_key
          LEFT JOIN mart.dim_customer c ON c.customer_key = f.customer_key
          LEFT JOIN mart.dim_product  p ON p.product_key  = f.product_key
         WHERE d.date_key IS NULL OR c.customer_key IS NULL OR p.product_key IS NULL) n ';
SET @sql += N'UNION ALL SELECT  8, N''No NULL keys or measures in fact_sales'',
  CASE WHEN n.c = 0 THEN N''PASS'' ELSE N''FAIL'' END,
  N''null_cells='' + CAST(n.c AS nvarchar(20))
  FROM (SELECT COUNT(*) AS c
          FROM mart.fact_sales
         WHERE order_id IS NULL OR date_key IS NULL OR customer_key IS NULL
            OR product_key IS NULL OR qty IS NULL OR line_revenue IS NULL) n ';
-- Grain check: the fact is ONE ROW PER ORDER LINE (order_line_id). Note:
-- (order_id, product_key) is NOT unique — one order may legitimately buy
-- the same product on two lines, and that is correct retail data.
SET @sql += N'UNION ALL SELECT  9, N''No duplicate order lines (order_line_id)'',
  CASE WHEN n.c = 0 THEN N''PASS'' ELSE N''FAIL'' END,
  N''duplicate_lines='' + CAST(n.c AS nvarchar(20))
  FROM (SELECT COUNT(*) AS c FROM (
          SELECT order_line_id
            FROM mart.fact_sales
           GROUP BY order_line_id
          HAVING COUNT(*) > 1) x) n ';
SET @sql += N'UNION ALL SELECT 10, N''Value sanity (qty > 0, revenue >= 0)'',
  CASE WHEN n.c = 0 THEN N''PASS'' ELSE N''FAIL'' END,
  N''bad_rows='' + CAST(n.c AS nvarchar(20))
  FROM (SELECT COUNT(*) AS c
          FROM mart.fact_sales
         WHERE qty <= 0 OR line_revenue < 0) n ';
SET @sql += N'UNION ALL SELECT 11, N''Mart not empty (fact_sales > 0 rows)'',
  CASE WHEN n.c > 0 THEN N''PASS'' ELSE N''FAIL'' END,
  N''fact_rows='' + CAST(n.c AS nvarchar(20))
  FROM (SELECT COUNT(*) AS c FROM mart.fact_sales) n;';

EXEC sys.sp_executesql @sql;
GO

-- Full report (one row per test)
SELECT TestNo, TestName, Result, Detail
FROM #quality_results
ORDER BY TestNo;

-- Verdict — pipeline\test-all.ps1 reads this row to gate the build
SELECT CASE WHEN SUM(CASE WHEN Result = N'FAIL' THEN 1 ELSE 0 END) = 0
            THEN N'PASS' ELSE N'FAIL' END                    AS QualityGate,
       COUNT(*)                                              AS TotalTests,
       SUM(CASE WHEN Result = N'PASS' THEN 1 ELSE 0 END)     AS Passed
FROM #quality_results;
GO