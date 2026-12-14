/* =====================================================================
   06-write-procs.sql — Write-path stored procedures (OLTP side)
   ---------------------------------------------------------------------
   WHY: the app must never touch OLTP tables directly. Every write goes
   through a stored procedure, so validation, referential checks, and
   permissions live in ONE place. Real-company pattern: the database
   enforces its own rules; the API is just a thin door.

   WHAT each proc does:
     sp_UpdateProductPrice — validates + updates products.unit_price
     sp_AddOrder           — validates + inserts an order header and one
                             line item in one transaction, returns ids

   Idempotent: CREATE OR ALTER — safe to re-run.
   Run AFTER 01-oltp-setup.sql. (07-security.sql grants EXECUTE on these.)
   ===================================================================== */
USE [TokoRetail];
GO

CREATE OR ALTER PROCEDURE dbo.sp_UpdateProductPrice
    @ProductId INT,
    @UnitPrice DECIMAL(18,2)
AS
BEGIN
    SET NOCOUNT ON;

    -- Validation lives with the data, not in the API
    IF @ProductId IS NULL OR @ProductId <= 0
        THROW 50001, 'ProductId must be a positive integer.', 1;
    IF @UnitPrice IS NULL OR @UnitPrice < 0
        THROW 50002, 'UnitPrice must be >= 0.', 1;

    UPDATE dbo.products
       SET unit_price = @UnitPrice
     WHERE product_id = @ProductId;

    -- 1 = updated, 0 = product not found (the API turns 0 into HTTP 404)
    SELECT @@ROWCOUNT AS RowsUpdated;
END
GO

CREATE OR ALTER PROCEDURE dbo.sp_AddOrder
    @CustomerId INT,
    @ProductId  INT,
    @Qty        INT
AS
BEGIN
    SET NOCOUNT ON;

    IF @CustomerId IS NULL OR @CustomerId <= 0
        THROW 50003, 'CustomerId must be a positive integer.', 1;
    IF @ProductId IS NULL OR @ProductId <= 0
        THROW 50004, 'ProductId must be a positive integer.', 1;
    IF @Qty IS NULL OR @Qty <= 0
        THROW 50005, 'Qty must be > 0.', 1;

    -- Referential checks INSIDE the proc (the DB enforces its own rules)
    IF NOT EXISTS (SELECT 1 FROM dbo.customers WHERE customer_id = @CustomerId)
        THROW 50006, 'Customer not found.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.products WHERE product_id = @ProductId)
        THROW 50007, 'Product not found.', 1;

    BEGIN TRANSACTION;
        INSERT INTO dbo.orders (customer_id, order_date, status)
        VALUES (@CustomerId, CAST(GETDATE() AS DATE), 'completed');
        DECLARE @orderId INT = SCOPE_IDENTITY();

        INSERT INTO dbo.order_items (order_id, product_id, qty)
        VALUES (@orderId, @ProductId, @Qty);
        DECLARE @itemId INT = SCOPE_IDENTITY();
    COMMIT TRANSACTION;

    SELECT @orderId AS OrderId, @itemId AS OrderItemId;
END
GO

PRINT '06-write-procs: sp_UpdateProductPrice + sp_AddOrder created.';
GO