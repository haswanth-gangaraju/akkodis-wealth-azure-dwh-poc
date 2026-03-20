-- ============================================================
-- 02_create_facts.sql
-- Azure Synapse Analytics — Wealth Management DWH
-- Fact tables: holdings (positions) and transactions
-- ============================================================

-- Fact: Holdings (point-in-time portfolio positions — daily snapshot)
CREATE TABLE fact_holdings (
    holding_sk      BIGINT        NOT NULL IDENTITY(1,1),
    client_sk       INT           NOT NULL,
    portfolio_sk    INT           NOT NULL,
    asset_sk        INT           NOT NULL,
    date_sk         INT           NOT NULL,
    units_held      DECIMAL(18,6) NOT NULL DEFAULT 0,
    market_price    DECIMAL(18,6) NOT NULL DEFAULT 0,
    market_value    DECIMAL(18,4) NOT NULL DEFAULT 0,
    book_cost       DECIMAL(18,4) NOT NULL DEFAULT 0,
    unrealised_pnl  DECIMAL(18,4) NOT NULL DEFAULT 0,  -- market_value - book_cost
    unrealised_pnl_pct DECIMAL(8,4),                   -- unrealised_pnl / book_cost
    weight_pct      DECIMAL(8,4),                      -- pct of portfolio total
    income_accrued  DECIMAL(18,4) NOT NULL DEFAULT 0,
    currency        CHAR(3)       NOT NULL DEFAULT 'GBP',
    fx_rate_to_gbp  DECIMAL(12,6) NOT NULL DEFAULT 1.0,
    market_value_gbp DECIMAL(18,4) GENERATED ALWAYS AS (market_value * fx_rate_to_gbp) STORED
)
WITH (
    DISTRIBUTION = HASH(client_sk),
    CLUSTERED COLUMNSTORE INDEX,
    PARTITION (
        date_sk RANGE RIGHT FOR VALUES (
            20240101, 20240401, 20240701, 20241001,
            20250101, 20250401, 20250701, 20251001
        )
    )
);

-- Fact: Transactions (buy/sell/dividend/fee events)
CREATE TABLE fact_transactions (
    txn_sk          BIGINT        NOT NULL IDENTITY(1,1),
    client_sk       INT           NOT NULL,
    portfolio_sk    INT           NOT NULL,
    asset_sk        INT           NOT NULL,
    date_sk         INT           NOT NULL,
    settlement_date_sk INT,
    txn_type        VARCHAR(30)   NOT NULL,  -- 'Buy' | 'Sell' | 'Dividend' | 'Fee' | 'Transfer In' | 'Transfer Out'
    quantity        DECIMAL(18,6) NOT NULL DEFAULT 0,
    price           DECIMAL(18,6) NOT NULL DEFAULT 0,
    gross_value     DECIMAL(18,4) NOT NULL DEFAULT 0,   -- quantity * price
    commission      DECIMAL(18,4) NOT NULL DEFAULT 0,
    tax             DECIMAL(18,4) NOT NULL DEFAULT 0,
    net_value       DECIMAL(18,4) NOT NULL DEFAULT 0,   -- gross_value - commission - tax
    currency        CHAR(3)       NOT NULL DEFAULT 'GBP',
    fx_rate_to_gbp  DECIMAL(12,6) NOT NULL DEFAULT 1.0,
    net_value_gbp   DECIMAL(18,4),
    source_system   VARCHAR(50)   NOT NULL DEFAULT 'portfolio_mgmt',
    is_reconciled   BIT           NOT NULL DEFAULT 0,
    loaded_at       DATETIME2     NOT NULL DEFAULT GETDATE()
)
WITH (
    DISTRIBUTION = HASH(client_sk),
    CLUSTERED COLUMNSTORE INDEX,
    PARTITION (
        date_sk RANGE RIGHT FOR VALUES (
            20240101, 20240401, 20240701, 20241001,
            20250101, 20250401, 20250701, 20251001
        )
    )
);

-- Staging tables for incremental loads
CREATE TABLE staging_holdings (
    client_id       VARCHAR(20)   NOT NULL,
    portfolio_id    VARCHAR(20)   NOT NULL,
    asset_id        VARCHAR(20)   NOT NULL,
    valuation_date  DATE          NOT NULL,
    units_held      DECIMAL(18,6),
    market_price    DECIMAL(18,6),
    market_value    DECIMAL(18,4),
    book_cost       DECIMAL(18,4),
    currency        CHAR(3),
    fx_rate_to_gbp  DECIMAL(12,6),
    load_batch_id   VARCHAR(50)
)
WITH (
    DISTRIBUTION = ROUND_ROBIN,
    HEAP
);

CREATE TABLE staging_transactions (
    client_id       VARCHAR(20)   NOT NULL,
    portfolio_id    VARCHAR(20)   NOT NULL,
    asset_id        VARCHAR(20),
    txn_date        DATE          NOT NULL,
    settlement_date DATE,
    txn_type        VARCHAR(30)   NOT NULL,
    quantity        DECIMAL(18,6),
    price           DECIMAL(18,6),
    gross_value     DECIMAL(18,4),
    commission      DECIMAL(18,4),
    tax             DECIMAL(18,4),
    net_value       DECIMAL(18,4),
    currency        CHAR(3),
    fx_rate_to_gbp  DECIMAL(12,6),
    source_system   VARCHAR(50),
    load_batch_id   VARCHAR(50)
)
WITH (
    DISTRIBUTION = ROUND_ROBIN,
    HEAP
);

-- Pipeline watermark table (ADF integration)
CREATE TABLE pipeline_watermark (
    pipeline_name   VARCHAR(100)  NOT NULL,
    last_run_date   DATE          NOT NULL,
    last_run_status VARCHAR(20)   NOT NULL DEFAULT 'Success',
    rows_processed  BIGINT        NOT NULL DEFAULT 0,
    updated_at      DATETIME2     NOT NULL DEFAULT GETDATE()
)
WITH (
    DISTRIBUTION = REPLICATE,
    CLUSTERED INDEX (pipeline_name)
);
