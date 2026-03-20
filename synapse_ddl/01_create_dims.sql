-- ============================================================
-- 01_create_dims.sql
-- Azure Synapse Analytics — Wealth Management DWH
-- Dimension tables with SCD Type 2 support
-- ============================================================

-- Date dimension (pre-populated via generator script)
CREATE TABLE dim_date (
    date_sk         INT          NOT NULL,
    calendar_date   DATE         NOT NULL,
    calendar_year   SMALLINT     NOT NULL,
    calendar_month  TINYINT      NOT NULL,
    calendar_day    TINYINT      NOT NULL,
    day_of_week     VARCHAR(10)  NOT NULL,
    fiscal_year     SMALLINT     NOT NULL,
    fiscal_quarter  TINYINT      NOT NULL,
    fiscal_month    TINYINT      NOT NULL,
    is_quarter_end  BIT          NOT NULL DEFAULT 0,
    is_year_end     BIT          NOT NULL DEFAULT 0,
    is_weekend      BIT          NOT NULL DEFAULT 0
)
WITH (
    DISTRIBUTION = REPLICATE,
    CLUSTERED COLUMNSTORE INDEX
);

-- Client dimension — SCD Type 2 (tracks risk profile & jurisdiction changes)
CREATE SEQUENCE seq_client_sk START WITH 1 INCREMENT BY 1;

CREATE TABLE dim_client (
    client_sk       INT          NOT NULL DEFAULT (NEXT VALUE FOR seq_client_sk),
    client_id       VARCHAR(20)  NOT NULL,
    client_name     VARCHAR(200) NOT NULL,
    client_type     VARCHAR(50)  NOT NULL,  -- 'Individual' | 'Institutional' | 'Trust' | 'Charity'
    risk_profile    VARCHAR(20)  NOT NULL,  -- 'Conservative' | 'Moderate' | 'Aggressive'
    jurisdiction    VARCHAR(10)  NOT NULL,  -- ISO country code
    relationship_mgr VARCHAR(100),
    onboarding_date DATE,
    is_current      BIT          NOT NULL DEFAULT 1,
    valid_from      DATE         NOT NULL DEFAULT (CAST(GETDATE() AS DATE)),
    valid_to        DATE         NOT NULL DEFAULT ('9999-12-31')
)
WITH (
    DISTRIBUTION = REPLICATE,
    CLUSTERED COLUMNSTORE INDEX
);

-- Portfolio dimension
CREATE TABLE dim_portfolio (
    portfolio_sk    INT          NOT NULL IDENTITY(1,1),
    portfolio_id    VARCHAR(20)  NOT NULL,
    portfolio_name  VARCHAR(200) NOT NULL,
    portfolio_type  VARCHAR(50)  NOT NULL,  -- 'Discretionary' | 'Advisory' | 'ISA' | 'SIPP' | 'GIA'
    benchmark       VARCHAR(100),           -- e.g., 'MSCI World', 'FTSE All-Share'
    currency        CHAR(3)      NOT NULL DEFAULT 'GBP',
    strategy        VARCHAR(100),           -- 'Balanced' | 'Growth' | 'Income' | 'Capital Preservation'
    inception_date  DATE,
    is_active       BIT          NOT NULL DEFAULT 1
)
WITH (
    DISTRIBUTION = REPLICATE,
    CLUSTERED COLUMNSTORE INDEX
);

-- Asset dimension
CREATE TABLE dim_asset (
    asset_sk        INT          NOT NULL IDENTITY(1,1),
    asset_id        VARCHAR(20)  NOT NULL,  -- ISIN or internal code
    asset_name      VARCHAR(200) NOT NULL,
    asset_class     VARCHAR(50)  NOT NULL,  -- 'Equity' | 'Fixed Income' | 'Cash' | 'Alternative'
    sub_asset_class VARCHAR(100),
    sector          VARCHAR(100),
    geography       VARCHAR(100),
    currency        CHAR(3)      NOT NULL DEFAULT 'GBP',
    exchange        VARCHAR(50),
    is_liquid       BIT          NOT NULL DEFAULT 1
)
WITH (
    DISTRIBUTION = REPLICATE,
    CLUSTERED COLUMNSTORE INDEX
);

-- Staging table for SCD2 updates
CREATE TABLE staging_client_updates (
    client_id       VARCHAR(20)  NOT NULL,
    client_name     VARCHAR(200) NOT NULL,
    client_type     VARCHAR(50)  NOT NULL,
    risk_profile    VARCHAR(20)  NOT NULL,
    jurisdiction    VARCHAR(10)  NOT NULL,
    relationship_mgr VARCHAR(100),
    load_date       DATE         NOT NULL DEFAULT (CAST(GETDATE() AS DATE))
)
WITH (
    DISTRIBUTION = ROUND_ROBIN,
    HEAP
);
