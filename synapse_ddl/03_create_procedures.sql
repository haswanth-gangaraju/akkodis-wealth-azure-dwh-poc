-- ============================================================
-- 03_create_procedures.sql
-- Azure Synapse Analytics — Wealth Management DWH
-- Stored procedures: SCD2, fact upserts, watermark management
-- ============================================================

-- SP: Update pipeline watermark on success
CREATE OR ALTER PROCEDURE SP_UpdateWatermark
    @pipeline_name   VARCHAR(100),
    @run_date        DATE,
    @rows_processed  BIGINT = 0,
    @status          VARCHAR(20) = 'Success'
AS
BEGIN
    MERGE pipeline_watermark AS tgt
    USING (SELECT @pipeline_name AS pipeline_name, @run_date AS run_date,
                  @rows_processed AS rows_processed, @status AS status) AS src
    ON tgt.pipeline_name = src.pipeline_name
    WHEN MATCHED THEN UPDATE SET
        last_run_date   = src.run_date,
        last_run_status = src.status,
        rows_processed  = src.rows_processed,
        updated_at      = GETDATE()
    WHEN NOT MATCHED THEN INSERT (pipeline_name, last_run_date, last_run_status, rows_processed)
        VALUES (src.pipeline_name, src.run_date, src.status, src.rows_processed);
END;
GO

-- SP: Get watermark (for ADF Lookup activity)
CREATE OR ALTER PROCEDURE SP_GetWatermark
    @pipeline_name VARCHAR(100)
AS
BEGIN
    SELECT COALESCE(MAX(last_run_date), '2020-01-01') AS last_run_date
    FROM pipeline_watermark
    WHERE pipeline_name = @pipeline_name;
END;
GO

-- SP: SCD Type 2 refresh for dim_client
CREATE OR ALTER PROCEDURE SP_RefreshDimClientSCD2
    @effective_date DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @effective_date = COALESCE(@effective_date, CAST(GETDATE() AS DATE));

    -- Step 1: Expire changed records (risk_profile or jurisdiction changed)
    UPDATE dim_client
    SET
        valid_to   = DATEADD(day, -1, @effective_date),
        is_current = 0
    FROM dim_client d
    INNER JOIN staging_client_updates s
        ON d.client_id = s.client_id
        AND d.is_current = 1
        AND (
            d.risk_profile <> s.risk_profile
            OR d.jurisdiction <> s.jurisdiction
        );

    -- Step 2: Insert new versions for changed records
    INSERT INTO dim_client (client_id, client_name, client_type, risk_profile, jurisdiction, relationship_mgr, is_current, valid_from, valid_to)
    SELECT
        s.client_id,
        s.client_name,
        s.client_type,
        s.risk_profile,
        s.jurisdiction,
        s.relationship_mgr,
        1,
        @effective_date,
        '9999-12-31'
    FROM staging_client_updates s
    WHERE NOT EXISTS (
        SELECT 1 FROM dim_client d
        WHERE d.client_id    = s.client_id
          AND d.is_current   = 1
          AND d.risk_profile = s.risk_profile
          AND d.jurisdiction = s.jurisdiction
    );

    -- Step 3: Insert brand-new clients (first time seen)
    INSERT INTO dim_client (client_id, client_name, client_type, risk_profile, jurisdiction, relationship_mgr, is_current, valid_from, valid_to)
    SELECT
        s.client_id, s.client_name, s.client_type, s.risk_profile,
        s.jurisdiction, s.relationship_mgr, 1, @effective_date, '9999-12-31'
    FROM staging_client_updates s
    WHERE NOT EXISTS (
        SELECT 1 FROM dim_client d WHERE d.client_id = s.client_id
    );

    -- Clean up staging
    TRUNCATE TABLE staging_client_updates;
END;
GO

-- SP: Load holdings fact (upsert from staging)
CREATE OR ALTER PROCEDURE SP_LoadHoldingsFact
    @load_date DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @load_date = COALESCE(@load_date, CAST(GETDATE() AS DATE));

    DECLARE @date_sk INT = CONVERT(INT, FORMAT(@load_date, 'yyyyMMdd'));

    -- Delete today's existing snapshot (idempotent reload)
    DELETE FROM fact_holdings WHERE date_sk = @date_sk;

    -- Insert from staging with SK lookups
    INSERT INTO fact_holdings (
        client_sk, portfolio_sk, asset_sk, date_sk,
        units_held, market_price, market_value, book_cost,
        unrealised_pnl, unrealised_pnl_pct, currency, fx_rate_to_gbp
    )
    SELECT
        c.client_sk,
        p.portfolio_sk,
        a.asset_sk,
        @date_sk,
        s.units_held,
        s.market_price,
        s.market_value,
        s.book_cost,
        s.market_value - s.book_cost                  AS unrealised_pnl,
        CASE WHEN s.book_cost <> 0
             THEN ROUND((s.market_value - s.book_cost) / s.book_cost, 4)
             ELSE NULL END                             AS unrealised_pnl_pct,
        COALESCE(s.currency, 'GBP'),
        COALESCE(s.fx_rate_to_gbp, 1.0)
    FROM staging_holdings s
    JOIN dim_client    c ON c.client_id    = s.client_id    AND c.is_current = 1
    JOIN dim_portfolio p ON p.portfolio_id = s.portfolio_id AND p.is_active  = 1
    JOIN dim_asset     a ON a.asset_id     = s.asset_id
    WHERE s.valuation_date = @load_date;

    -- Update weight_pct within each portfolio
    WITH portfolio_totals AS (
        SELECT portfolio_sk, date_sk, SUM(market_value_gbp) AS total_gbp
        FROM fact_holdings
        WHERE date_sk = @date_sk
        GROUP BY portfolio_sk, date_sk
    )
    UPDATE h
    SET weight_pct = ROUND(h.market_value_gbp / NULLIF(pt.total_gbp, 0) * 100, 4)
    FROM fact_holdings h
    JOIN portfolio_totals pt ON h.portfolio_sk = pt.portfolio_sk AND h.date_sk = pt.date_sk
    WHERE h.date_sk = @date_sk;

    DECLARE @rows INT = @@ROWCOUNT;
    EXEC SP_UpdateWatermark 'PL_LoadHoldings', @load_date, @rows;
    TRUNCATE TABLE staging_holdings;
END;
GO
