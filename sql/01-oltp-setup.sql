/* ============================================================================
   01-oltp-setup.sql — THE SOURCE SYSTEM (OLTP)
   Creates the TokoRetail database (guide Ch. 02 schema) with richer sample
   data: 12 customers, 15 products, 60 orders across 2026, ~150 line items.
   Run on: your SQL Server instance (e.g., localhost\SQLEXPRESS).
   Safe to re-run: drops and recreates the database.
   ============================================================================ */

IF DB_ID('TokoRetail') IS NOT NULL
BEGIN
    ALTER DATABASE TokoRetail SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE TokoRetail;
END
GO
CREATE DATABASE TokoRetail;
GO
USE TokoRetail;
GO

-- ============================ TABLES (Ch. 02) ============================
CREATE TABLE dbo.customers (
    customer_id   INT IDENTITY(1,1) PRIMARY KEY,
    name          NVARCHAR(100) NOT NULL,
    city          NVARCHAR(50),
    email         NVARCHAR(100) UNIQUE,
    signup_date   DATE NOT NULL DEFAULT GETDATE(),
    -- Project extension vs Ch. 02: the mart's dim_customer needs a segment
    -- (Ch. 20). Real OLTP systems commonly carry a tier/segment column.
    segment       NVARCHAR(30) NOT NULL DEFAULT 'Retail'
);

CREATE TABLE dbo.products (
    product_id    INT IDENTITY(1,1) PRIMARY KEY,
    name          NVARCHAR(100) NOT NULL,
    category      NVARCHAR(50),
    unit_price    DECIMAL(10,2) NOT NULL CHECK (unit_price >= 0)
);

CREATE TABLE dbo.orders (
    order_id      INT IDENTITY(1,1) PRIMARY KEY,
    customer_id   INT NOT NULL FOREIGN KEY REFERENCES dbo.customers(customer_id),
    order_date    DATE NOT NULL,
    status        NVARCHAR(20) NOT NULL DEFAULT 'pending'
);

CREATE TABLE dbo.order_items (
    order_item_id INT IDENTITY(1,1) PRIMARY KEY,
    order_id      INT NOT NULL FOREIGN KEY REFERENCES dbo.orders(order_id),
    product_id    INT NOT NULL FOREIGN KEY REFERENCES dbo.products(product_id),
    qty           INT NOT NULL CHECK (qty > 0)
);
GO

-- ============================ SAMPLE DATA ============================
-- 12 customers (5 cities, 3 segments)
INSERT INTO dbo.customers (name, city, email, signup_date, segment) VALUES
 ('Andi','Jakarta','andi@example.com','2025-03-14','Retail'),
 ('Budi','Bandung','budi@example.com','2025-05-02','Member'),
 ('Citra','Jakarta','citra@example.com','2025-06-18','Corporate'),
 ('Dewi','Surabaya','dewi@example.com','2025-07-22','Retail'),
 ('Eko','Medan','eko@example.com','2025-08-09','Member'),
 ('Fitri','Jakarta','fitri@example.com','2025-09-30','Retail'),
 ('Gala','Bandung','gala@example.com','2025-10-11','Corporate'),
 ('Hana','Bali','hana@example.com','2025-11-05','Member'),
 ('Irfan','Surabaya','irfan@example.com','2025-11-27','Retail'),
 ('Joko','Medan','joko@example.com','2025-12-15','Corporate'),
 ('Kirana','Bali','kirana@example.com','2026-01-08','Retail'),
 ('Lukman','Jakarta','lukman@example.com','2026-02-20','Member');

-- 15 products across 4 categories
INSERT INTO dbo.products (name, category, unit_price) VALUES
 ('Notebook','Stationery',15000), ('Pen','Stationery',5000),
 ('Desk Lamp','Home',85000), ('Chair','Home',250000),
 ('Desk','Home',450000), ('Stapler','Stationery',25000),
 ('Whiteboard','Office',175000), ('Marker Set','Stationery',35000),
 ('Bookshelf','Home',320000), ('Monitor Stand','Office',95000),
 ('Keyboard','Electronics',185000), ('Mouse','Electronics',75000),
 ('Headset','Electronics',210000), ('Webcam','Electronics',350000),
 ('Cable Organizer','Office',28000);
GO

-- 60 orders spread across 2026 (random customer/date/status)
;WITH n AS (
    SELECT 1 AS i
    UNION ALL
    SELECT i + 1 FROM n WHERE i < 60
)
INSERT INTO dbo.orders (customer_id, order_date, status)
SELECT
    1 + ABS(CHECKSUM(NEWID())) % 12,
    DATEADD(DAY, ABS(CHECKSUM(NEWID())) % 340, '2026-01-01'),
    CASE WHEN ABS(CHECKSUM(NEWID())) % 10 < 7 THEN 'completed'
         WHEN ABS(CHECKSUM(NEWID())) % 10 < 9 THEN 'shipped'
         ELSE 'pending' END
FROM n
OPTION (MAXRECURSION 0);

-- 1–4 line items per order (~150 total); line count is deterministic per order
INSERT INTO dbo.order_items (order_id, product_id, qty)
SELECT o.order_id,
       1 + ABS(CHECKSUM(NEWID())) % 15,
       1 + ABS(CHECKSUM(NEWID())) % 5
FROM dbo.orders o
CROSS APPLY (SELECT 1 AS line_no UNION ALL SELECT 2 UNION ALL SELECT 3 UNION ALL SELECT 4) ln
WHERE ln.line_no <= 1 + ABS(CHECKSUM(o.order_id * 7)) % 4;
GO

-- ============================ QUICK CHECK ============================
SELECT 'customers' AS tbl, COUNT(*) AS rows_ FROM dbo.customers
UNION ALL SELECT 'products',   COUNT(*) FROM dbo.products
UNION ALL SELECT 'orders',     COUNT(*) FROM dbo.orders
UNION ALL SELECT 'order_items', COUNT(*) FROM dbo.order_items;
GO