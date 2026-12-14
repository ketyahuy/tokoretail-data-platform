/* ============================================================================
   02-warehouse-setup.sql — THE WAREHOUSE (guide Ch. 20)
   Creates TokoRetailDW with three layers:
     raw  — faithful copies of the OLTP tables (+ _loaded_at stamp)
     stg  — typed, cleaned staging
     mart — star schema: dim_date, dim_customer, dim_product, fact_sales
   Run AFTER 01-oltp-setup.sql, on the same SQL Server instance.
   Safe to re-run: drops and recreates the database.
   ============================================================================ */

IF DB_ID('TokoRetailDW') IS NOT NULL
BEGIN
    ALTER DATABASE TokoRetailDW SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE TokoRetailDW;
END
GO
CREATE DATABASE TokoRetailDW;
GO
USE TokoRetailDW;
GO

-- NOTE: CREATE SCHEMA must be the ONLY statement in its batch (like
-- CREATE VIEW / CREATE PROCEDURE), so each one gets its own GO.
CREATE SCHEMA raw;
GO
CREATE SCHEMA stg;
GO
CREATE SCHEMA mart;
GO

-- ============================ RAW layer ============================
-- Faithful copies: loose types on purpose + a load stamp.
-- Why keep raw? Reprocessability, auditability, schema evolution (Ch. 20 §4).
CREATE TABLE raw.customers (
    customer_id INT, name NVARCHAR(100), city NVARCHAR(50),
    email NVARCHAR(100), signup_date DATE, segment NVARCHAR(30),
    _loaded_at DATETIME2 DEFAULT SYSUTCDATETIME()
);
CREATE TABLE raw.products (
    product_id INT, name NVARCHAR(100), category NVARCHAR(50),
    unit_price DECIMAL(10,2),
    _loaded_at DATETIME2 DEFAULT SYSUTCDATETIME()
);
CREATE TABLE raw.orders (
    order_id INT, customer_id INT, order_date DATE, status NVARCHAR(20),
    _loaded_at DATETIME2 DEFAULT SYSUTCDATETIME()
);
CREATE TABLE raw.order_items (
    order_item_id INT, order_id INT, product_id INT, qty INT,
    _loaded_at DATETIME2 DEFAULT SYSUTCDATETIME()
);
GO

-- ============================ STG layer ============================
-- Typed & cleaned staging (Ch. 20 §4). Only the transform step reads this.
CREATE TABLE stg.customers (
    customer_id INT PRIMARY KEY, customer_name NVARCHAR(100) NOT NULL,
    city NVARCHAR(50), email NVARCHAR(100), signup_date DATE, segment NVARCHAR(30)
);
CREATE TABLE stg.products (
    product_id INT PRIMARY KEY, product_name NVARCHAR(100) NOT NULL,
    category NVARCHAR(50), unit_price DECIMAL(10,2) NOT NULL
);
CREATE TABLE stg.orders (
    order_id INT PRIMARY KEY, customer_id INT NOT NULL,
    order_date DATE NOT NULL, status NVARCHAR(20) NOT NULL
);
CREATE TABLE stg.order_items (
    order_item_id INT PRIMARY KEY, order_id INT NOT NULL,
    product_id INT NOT NULL, qty INT NOT NULL
);
GO

-- ============================ MART layer (star schema) ============================
-- Grain: ONE ROW PER ORDER LINE (declared first — Ch. 20 §3).
CREATE TABLE mart.dim_date (
    date_key INT PRIMARY KEY,             -- 20260115 format
    full_date DATE NOT NULL,
    year INT NOT NULL, month INT NOT NULL, quarter INT NOT NULL,
    day_name NVARCHAR(10) NOT NULL
);

CREATE TABLE mart.dim_customer (
    customer_key INT PRIMARY KEY,         -- = customer_id (stable natural key;
    customer_name NVARCHAR(100) NOT NULL, -- production would use surrogates + SCD)
    city NVARCHAR(50), segment NVARCHAR(30)
);

CREATE TABLE mart.dim_product (
    product_key INT PRIMARY KEY,
    product_name NVARCHAR(100) NOT NULL,
    category NVARCHAR(50), unit_price DECIMAL(10,2) NOT NULL
);

CREATE TABLE mart.fact_sales (
    order_line_id INT PRIMARY KEY,        -- grain: one row per order line
    order_id INT NOT NULL,                -- kept so we can COUNT(DISTINCT order_id)
    date_key INT NOT NULL REFERENCES mart.dim_date(date_key),
    customer_key INT NOT NULL REFERENCES mart.dim_customer(customer_key),
    product_key INT NOT NULL REFERENCES mart.dim_product(product_key),
    qty INT NOT NULL,
    unit_price DECIMAL(10,2) NOT NULL,
    line_revenue AS (qty * unit_price)    -- computed column: always consistent
);
GO

PRINT 'Warehouse TokoRetailDW created: raw / stg / mart schemas ready.';
GO