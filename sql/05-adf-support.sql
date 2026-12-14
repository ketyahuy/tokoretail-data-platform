/* ============================================================================
   05-adf-support.sql — helpers used by the Azure Data Factory pipeline
   Creates raw.sp_ResetRaw: truncates the four raw tables so the ADF Copy
   activities can reload them idempotently (land = truncate + copy).
   Run AFTER 02-warehouse-setup.sql. Idempotent: safe to re-run.
   ============================================================================ */

USE TokoRetailDW;
GO

CREATE OR ALTER PROCEDURE raw.sp_ResetRaw
AS
BEGIN
    SET NOCOUNT ON;
    TRUNCATE TABLE raw.order_items;
    TRUNCATE TABLE raw.orders;
    TRUNCATE TABLE raw.products;
    TRUNCATE TABLE raw.customers;
END
GO

PRINT 'raw.sp_ResetRaw created (used by ADF pipeline pl_elt).';
GO