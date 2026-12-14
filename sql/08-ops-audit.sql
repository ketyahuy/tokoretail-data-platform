/* =====================================================================
   08-ops-audit.sql — Pipeline audit table (ops.pipeline_runs)
   ---------------------------------------------------------------------
   WHAT: an `ops` schema + one row per pipeline run: when it started and
   finished, SUCCESS/FAILED, and the key counts (raw orders, fact rows,
   mart revenue). Plus `ops.vw_last_run` for a quick "last run" view.

   WHY: monitoring. Real platforms answer "when did the pipeline last
   run, and did it succeed?" from an audit table — not from memory.
   Both writers record here:
     - pipeline\run-pipeline.ps1        (local runs)
     - POST /api/pipeline/run           (dashboard runs)
   Readers:
     - GET /api/pipeline/status + the dashboard "Pipeline monitor" strip
     - GET /api/health includes the last run

   Idempotent: safe to re-run. Run AFTER 02-warehouse-setup.sql.
   ===================================================================== */
USE [TokoRetailDW];
GO

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'ops')
    EXEC ('CREATE SCHEMA ops');   -- CREATE SCHEMA can't sit inside IF directly
GO

IF OBJECT_ID('ops.pipeline_runs', 'U') IS NULL
CREATE TABLE ops.pipeline_runs (
    run_id        INT IDENTITY(1,1) PRIMARY KEY,
    environment   NVARCHAR(20)  NOT NULL,          -- DEV / UAT
    started_at    DATETIME2(0)  NOT NULL,
    finished_at   DATETIME2(0)  NULL,
    status        NVARCHAR(20)  NOT NULL,          -- RUNNING / SUCCESS / FAILED
    raw_orders    INT           NULL,
    fact_rows     INT           NULL,
    mart_revenue  DECIMAL(18,2) NULL,
    error_message NVARCHAR(400) NULL
);
GO

CREATE OR ALTER VIEW ops.vw_last_run AS
    SELECT TOP 1 run_id, environment, started_at, finished_at, status,
                 raw_orders, fact_rows, mart_revenue, error_message
    FROM ops.pipeline_runs
    ORDER BY run_id DESC;
GO

PRINT '08-ops-audit: ops.pipeline_runs ready.';
GO