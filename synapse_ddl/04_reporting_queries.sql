-- ============================================================
-- 04_reporting_queries.sql
-- Azure Synapse Analytics — Wealth Management DWH
-- Financial reporting views & parameterised queries
-- ============================================================

-- View: Quarter-end AUM summary by client and asset class
CREATE OR ALTER VIEW vw_qe_aum_by_client_asset_class AS
SELECT
    c.client_name,
    c.client_type,
    c.risk_profile,
    p.portfolio_type,
    a.asset_class,
    d.fiscal_year,
    d.fiscal_quarter,
    d.calendar_date                         AS valuation_date,
    SUM(h.market_value_gbp)                 AS aum_gbp,
    SUM(h.unrealised_pnl)                   AS total_unrealised_pnl,
    SUM(h.book_cost)                        AS total_book_cost,
    ROUND(
        SUM(h.unrealised_pnl) / NULLIF(SUM(h.book_cost), 0) * 100, 2
    )                                       AS portfolio_return_pct
FROM fact_holdings h
JOIN dim_client    c ON h.client_sk    = c.client_sk
JOIN dim_portfolio p ON h.portfolio_sk = p.portfolio_sk
JOIN dim_asset     a ON h.asset_sk     = a.asset_sk
JOIN dim_date      d ON h.date_sk      = d.date_sk
WHERE d.is_quarter_end = 1
  AND c.is_current = 1
GROUP BY
    c.client_name, c.client_type, c.risk_profile, p.portfolio_type,
    a.asset_class, d.fiscal_year, d.fiscal_quarter, d.calendar_date;
GO

-- View: Monthly transaction summary for fee and trade reporting
CREATE OR ALTER VIEW vw_monthly_transaction_summary AS
SELECT
    c.client_name,
    p.portfolio_type,
    a.asset_class,
    d.fiscal_year,
    d.fiscal_month,
    t.txn_type,
    COUNT(t.txn_sk)                         AS trade_count,
    SUM(t.gross_value)                      AS gross_trade_value,
    SUM(t.commission)                       AS total_commission,
    SUM(t.tax)                              AS total_tax,
    SUM(t.net_value)                        AS net_trade_value,
    AVG(t.price)                            AS avg_execution_price
FROM fact_transactions t
JOIN dim_client    c ON t.client_sk    = c.client_sk
JOIN dim_portfolio p ON t.portfolio_sk = p.portfolio_sk
JOIN dim_asset     a ON t.asset_sk     = a.asset_sk
JOIN dim_date      d ON t.date_sk      = d.date_sk
WHERE c.is_current = 1
GROUP BY
    c.client_name, p.portfolio_type, a.asset_class,
    d.fiscal_year, d.fiscal_month, t.txn_type;
GO

-- Parameterised query: Client portfolio snapshot for a given date
-- Usage: Replace @as_of_date with the target valuation date
DECLARE @as_of_date DATE = '2025-03-31';
DECLARE @date_sk    INT  = CONVERT(INT, FORMAT(@as_of_date, 'yyyyMMdd'));

SELECT
    c.client_id,
    c.client_name,
    c.risk_profile,
    p.portfolio_id,
    p.portfolio_name,
    p.portfolio_type,
    a.asset_class,
    a.asset_name,
    h.units_held,
    h.market_price,
    h.market_value_gbp,
    h.book_cost,
    h.unrealised_pnl,
    h.unrealised_pnl_pct,
    h.weight_pct,
    -- Running total per portfolio
    SUM(h.market_value_gbp) OVER (
        PARTITION BY h.portfolio_sk
    )                                           AS portfolio_total_aum,
    -- Rank within portfolio by value
    RANK() OVER (
        PARTITION BY h.portfolio_sk
        ORDER BY h.market_value_gbp DESC
    )                                           AS holding_rank
FROM fact_holdings h
JOIN dim_client    c ON h.client_sk    = c.client_sk AND c.is_current = 1
JOIN dim_portfolio p ON h.portfolio_sk = p.portfolio_sk
JOIN dim_asset     a ON h.asset_sk     = a.asset_sk
WHERE h.date_sk = @date_sk
ORDER BY c.client_name, p.portfolio_name, h.market_value_gbp DESC;
GO

-- Reporting query: Risk profile exposure (for FCA reporting)
-- Aggregates total AUM by risk profile at latest quarter-end
WITH latest_qe AS (
    SELECT MAX(date_sk) AS max_qe_date_sk
    FROM fact_holdings h
    JOIN dim_date d ON h.date_sk = d.date_sk
    WHERE d.is_quarter_end = 1
)
SELECT
    c.risk_profile,
    a.asset_class,
    SUM(h.market_value_gbp)                         AS total_aum_gbp,
    ROUND(
        SUM(h.market_value_gbp) /
        SUM(SUM(h.market_value_gbp)) OVER () * 100, 2
    )                                               AS pct_total_aum,
    COUNT(DISTINCT c.client_id)                     AS client_count,
    AVG(h.unrealised_pnl_pct) * 100                AS avg_unrealised_return_pct
FROM fact_holdings h
JOIN dim_client    c ON h.client_sk = c.client_sk AND c.is_current = 1
JOIN dim_asset     a ON h.asset_sk  = a.asset_sk
JOIN latest_qe    lq ON h.date_sk   = lq.max_qe_date_sk
GROUP BY c.risk_profile, a.asset_class
ORDER BY c.risk_profile, total_aum_gbp DESC;
GO
