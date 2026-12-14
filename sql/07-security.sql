/* =====================================================================
   07-security.sql — Least-privilege SQL login (production pattern)
   ---------------------------------------------------------------------
   WHY: DEV uses Windows auth (zero friction on a laptop). This script
   creates the login the app would use in PROD — a service account with
   the MINIMAL permissions it needs, nothing more:

     TokoRetailDW (warehouse)
       SELECT            on mart      -> analytics reads only the mart
       EXECUTE           on mart      -> run sp_RefreshMart (transform)
       SELECT/INSERT/ALTER on raw     -> the app's ELT landing step
                                         (TRUNCATE needs ALTER)
     TokoRetail (OLTP source)
       SELECT            on dbo       -> the ELT landing step reads source
       EXECUTE           on the 2 write procs ONLY
                                         -> no table-level DML at all;
                                            writes go through 06-write-procs.sql

   The password below is a PLACEHOLDER. Real deployments never put
   secrets in scripts: use a Key Vault reference or an environment
   variable (see docs\ENVIRONMENTS.md — config layering).

   Idempotent: safe to re-run. Run AFTER 06-write-procs.sql.
   ===================================================================== */
USE [master];
GO

-- 1. Server login (SQL authentication)
IF NOT EXISTS (SELECT 1 FROM sys.sql_logins WHERE name = 'tokoretail_app')
    CREATE LOGIN [tokoretail_app]
        WITH PASSWORD = 'ChangeMe!2026#Local', CHECK_POLICY = OFF;
GO

-- 2. Warehouse user + minimal grants
USE [TokoRetailDW];
GO
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'tokoretail_app')
    CREATE USER [tokoretail_app] FOR LOGIN [tokoretail_app];
GO
GRANT SELECT  ON SCHEMA::mart TO tokoretail_app;  -- read the star schema
GRANT EXECUTE ON SCHEMA::mart TO tokoretail_app;  -- run sp_RefreshMart
GRANT SELECT, INSERT, ALTER ON SCHEMA::raw TO tokoretail_app; -- ELT landing
GO

-- 3. OLTP user + minimal grants
USE [TokoRetail];
GO
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'tokoretail_app')
    CREATE USER [tokoretail_app] FOR LOGIN [tokoretail_app];
GO
GRANT SELECT ON SCHEMA::dbo TO tokoretail_app;    -- ELT landing reads source
GRANT EXECUTE ON OBJECT::dbo.sp_UpdateProductPrice TO tokoretail_app;
GRANT EXECUTE ON OBJECT::dbo.sp_AddOrder           TO tokoretail_app;
GO

PRINT '07-security: tokoretail_app login + least-privilege grants done.';
GO