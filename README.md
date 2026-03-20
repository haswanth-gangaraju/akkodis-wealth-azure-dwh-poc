# Akkodis Wealth Azure DWH POC

> Azure Data Warehouse modernisation for a wealth management client — ADLS Gen2 + Azure Data Factory + Azure Synapse Analytics

## Overview

This POC demonstrates a production-ready Azure data warehouse architecture for financial reporting in a wealth management context. It implements the full data engineering lifecycle as a **sole contractor engagement**: raw data ingestion from ADLS Gen2, ELT orchestration via ADF, dimensional modelling in Synapse dedicated SQL pool, and governance-ready data mart outputs.

## Architecture

```
┌─────────────────────────────────────────────────────────────────────┐
│                     ADLS Gen2 (Data Lake)                           │
│  ┌──────────────┐  ┌──────────────┐  ┌──────────────────────────┐  │
│  │ Bronze Layer │  │ Silver Layer │  │     Gold Layer (DWH)     │  │
│  │ raw/          │→│ curated/      │→│ reporting/               │  │
│  │ portfolio/    │  │ portfolio/    │  │ star_schema/             │  │
│  │ trades/       │  │ trades/       │  │ dim_client/              │  │
│  │ clients/      │  │ clients/      │  │ dim_portfolio/           │  │
│  └──────────────┘  └──────────────┘  │ fact_holdings/           │  │
│                                       │ fact_transactions/        │  │
│                                       └──────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────┘
          ↑ ADF Parameterised Pipelines (copy + transform)
          ↓ Synapse Analytics Dedicated SQL Pool (star schema)
```

## Key Components

| Component | Technology | Purpose |
|-----------|-----------|---------|
| Bronze Layer | ADLS Gen2 / Parquet | Raw ingestion — immutable source of truth |
| Silver Layer | ADLS Gen2 / Delta-like Parquet | Cleansed, deduplicated, type-cast |
| Gold Layer | Synapse Dedicated SQL Pool | Star schema for financial reporting |
| Orchestration | Azure Data Factory | Parameterised ELT pipelines |
| Dimensional Model | Synapse T-SQL | Star schema — SCD Type 2 dimensions + fact tables |

## Dimensional Model (Star Schema)

```
                    ┌─────────────────┐
                    │   dim_client    │
                    │ client_sk (PK)  │
                    │ client_id       │
                    │ client_name     │
                    │ risk_profile    │
                    │ jurisdiction    │
                    │ is_current      │ ← SCD Type 2
                    │ valid_from      │
                    │ valid_to        │
                    └────────┬────────┘
                             │
┌──────────────┐    ┌────────┴────────┐    ┌─────────────────┐
│dim_portfolio │    │ fact_holdings   │    │   dim_asset     │
│portfolio_sk  │────│ holding_sk (PK) │────│ asset_sk (PK)   │
│portfolio_id  │    │ client_sk (FK)  │    │ asset_id        │
│portfolio_type│    │ portfolio_sk    │    │ asset_class     │
│benchmark     │    │ asset_sk        │    │ sector          │
│currency      │    │ date_sk         │    │ geography       │
└──────────────┘    │ market_value    │    └─────────────────┘
                    │ units_held      │
                    │ unrealised_pnl  │    ┌─────────────────┐
                    │ weight_pct      │    │    dim_date     │
                    └────────┬────────┘    │ date_sk (PK)    │
                             │             │ calendar_date   │
                    ┌────────┴────────┐    │ fiscal_year     │
                    │fact_transactions│    │ fiscal_quarter  │
                    │ txn_sk (PK)     │    │ is_quarter_end  │
                    │ client_sk (FK)  │    └─────────────────┘
                    │ portfolio_sk    │
                    │ asset_sk        │
                    │ date_sk         │
                    │ txn_type        │
                    │ quantity        │
                    │ price           │
                    │ gross_value     │
                    │ net_value       │
                    └─────────────────┘
```

## ADF Pipeline Design

### `PL_Ingest_WealthData` (Master pipeline — parameterised)

```json
Parameters:
  - ingestion_date:    string  (default: "@utcnow()")
  - source_system:     string  (e.g., "portfolio_mgmt", "custody")
  - data_layer:        string  ("bronze" | "silver" | "gold")

Activities:
  1. LKP_GetWatermark       → Lookup last successful run date
  2. CPY_BronzeIngestion     → Copy raw files to ADLS Bronze (Parquet)
  3. DFT_SilverTransform     → Data Flow: cleanse + deduplicate → Silver
  4. SP_LoadGoldFacts         → Synapse SP: upsert fact tables in star schema
  5. SP_RefreshDimSCD2        → Synapse SP: apply SCD Type 2 logic to dimensions
  6. SP_UpdateWatermark       → Update pipeline watermark on success
```

### Parameterisation Pattern

```json
{
  "name": "CPY_BronzeIngestion",
  "type": "Copy",
  "source": {
    "type": "RestSource",
    "baseUrl": "@{concat('https://', pipeline().parameters.source_system, '.internal/api/v1/')}"
  },
  "sink": {
    "type": "ParquetSink",
    "storeSettings": {
      "type": "AzureBlobFSWriteSettings",
      "fileNamePrefix": "@{concat(pipeline().parameters.data_layer, '/',
                          formatDateTime(pipeline().parameters.ingestion_date, 'yyyy/MM/dd'))}"
    }
  }
}
```

## Azure Synapse — Dedicated SQL Pool

### Performance Configuration

```sql
-- Distribution strategy for fact tables (hash on client_sk for colocation)
CREATE TABLE fact_holdings (
    holding_sk      BIGINT       NOT NULL,
    client_sk       INT          NOT NULL,
    portfolio_sk    INT          NOT NULL,
    asset_sk        INT          NOT NULL,
    date_sk         INT          NOT NULL,
    market_value    DECIMAL(18,4),
    units_held      DECIMAL(18,6),
    unrealised_pnl  DECIMAL(18,4),
    weight_pct      DECIMAL(8,4)
)
WITH (
    DISTRIBUTION = HASH(client_sk),   -- co-locate with dim_client
    CLUSTERED COLUMNSTORE INDEX,       -- columnar compression for analytics
    PARTITION (date_sk RANGE RIGHT FOR VALUES (20240101, 20240401, 20240701, 20241001))
);

-- Replicated small dimensions (< 2GB)
CREATE TABLE dim_asset (
    asset_sk    INT          NOT NULL,
    asset_id    VARCHAR(20)  NOT NULL,
    asset_class VARCHAR(50),
    sector      VARCHAR(100),
    geography   VARCHAR(100)
)
WITH (
    DISTRIBUTION = REPLICATE,
    CLUSTERED COLUMNSTORE INDEX
);
```

## Financial Reporting Queries

### Quarter-End Holdings Report

```sql
-- portfolio_holdings_qe.sql
WITH qe_holdings AS (
    SELECT
        c.client_name,
        c.risk_profile,
        p.portfolio_type,
        a.asset_class,
        a.sector,
        d.fiscal_quarter,
        d.fiscal_year,
        SUM(h.market_value)    AS total_market_value,
        SUM(h.unrealised_pnl)  AS total_unrealised_pnl,
        AVG(h.weight_pct)      AS avg_weight_pct
    FROM fact_holdings h
    JOIN dim_client    c ON h.client_sk    = c.client_sk
    JOIN dim_portfolio p ON h.portfolio_sk = p.portfolio_sk
    JOIN dim_asset     a ON h.asset_sk     = a.asset_sk
    JOIN dim_date      d ON h.date_sk      = d.date_sk
    WHERE d.is_quarter_end = 1
      AND c.is_current = 1
    GROUP BY
        c.client_name, c.risk_profile, p.portfolio_type,
        a.asset_class, a.sector, d.fiscal_quarter, d.fiscal_year
)
SELECT
    *,
    SUM(total_market_value) OVER (PARTITION BY client_name, fiscal_quarter, fiscal_year)
        AS client_total_aum,
    ROUND(total_market_value /
        NULLIF(SUM(total_market_value) OVER (PARTITION BY client_name, fiscal_quarter, fiscal_year), 0) * 100, 2)
        AS pct_of_aum
FROM qe_holdings
ORDER BY fiscal_year DESC, fiscal_quarter DESC, client_name, total_market_value DESC;
```

### Performance Attribution by Asset Class

```sql
-- performance_attribution.sql
SELECT
    c.client_name,
    a.asset_class,
    d.fiscal_quarter,
    SUM(t.gross_value)                              AS gross_trade_value,
    SUM(t.net_value)                                AS net_trade_value,
    SUM(t.gross_value - t.net_value)                AS total_fees_costs,
    COUNT(DISTINCT t.txn_sk)                        AS trade_count,
    ROUND(AVG(h.unrealised_pnl / NULLIF(h.market_value - h.unrealised_pnl, 0)) * 100, 2)
                                                    AS avg_unrealised_return_pct
FROM fact_transactions t
JOIN fact_holdings   h ON t.client_sk = h.client_sk AND t.asset_sk = h.asset_sk AND t.date_sk = h.date_sk
JOIN dim_client      c ON t.client_sk  = c.client_sk
JOIN dim_asset       a ON t.asset_sk   = a.asset_sk
JOIN dim_date        d ON t.date_sk    = d.date_sk
WHERE c.is_current = 1
GROUP BY c.client_name, a.asset_class, d.fiscal_quarter
ORDER BY d.fiscal_quarter DESC, c.client_name, gross_trade_value DESC;
```

## SCD Type 2 Implementation

```sql
-- SP_RefreshDimSCD2 — stored procedure for dimension updates
CREATE OR ALTER PROCEDURE SP_RefreshDimSCD2
    @effective_date DATE = NULL
AS
BEGIN
    SET @effective_date = COALESCE(@effective_date, CAST(GETDATE() AS DATE));

    -- Expire changed records
    UPDATE dim_client
    SET
        valid_to   = DATEADD(day, -1, @effective_date),
        is_current = 0
    FROM dim_client d
    INNER JOIN staging_client_updates s
        ON d.client_id = s.client_id
        AND d.is_current = 1
        AND (d.risk_profile <> s.risk_profile OR d.jurisdiction <> s.jurisdiction);

    -- Insert new versions
    INSERT INTO dim_client (client_sk, client_id, client_name, risk_profile, jurisdiction, is_current, valid_from, valid_to)
    SELECT
        NEXT VALUE FOR seq_client_sk,
        s.client_id,
        s.client_name,
        s.risk_profile,
        s.jurisdiction,
        1,
        @effective_date,
        '9999-12-31'
    FROM staging_client_updates s
    WHERE NOT EXISTS (
        SELECT 1 FROM dim_client d
        WHERE d.client_id = s.client_id AND d.is_current = 1
          AND d.risk_profile = s.risk_profile AND d.jurisdiction = s.jurisdiction
    );
END;
```

## Data Governance

- **Row-level security** via Synapse `SECURITY POLICY` — analysts see only their assigned client portfolios
- **Column masking** on PII fields (client_name, jurisdiction) for non-privileged roles
- **ADLS Gen2 ACLs** — Bronze read-only for ADF service principal; Gold read-only for Synapse workspace MSI
- **Pipeline lineage** tracked via ADF run history + custom watermark table

## Quick Start (Local Validation)

```bash
# Install dependencies
pip install -r requirements.txt

# Validate SQL scripts (syntax check)
python scripts/validate_sql.py --dir synapse_ddl/

# Generate sample data
python scripts/generate_sample_data.py --clients 50 --portfolios 200 --days 90

# Run dimensional model assertions
python scripts/assert_star_schema.py
```

## Project Structure

```
akkodis-wealth-azure-dwh-poc/
├── adf_pipelines/              ← ADF pipeline JSON definitions
│   ├── PL_Ingest_WealthData.json
│   └── PL_Refresh_Dimensions.json
├── synapse_ddl/                ← DDL scripts for Synapse dedicated SQL pool
│   ├── 01_create_dims.sql
│   ├── 02_create_facts.sql
│   ├── 03_create_procedures.sql
│   └── 04_reporting_queries.sql
├── scripts/                    ← Python utility scripts
│   ├── generate_sample_data.py
│   ├── validate_sql.py
│   └── assert_star_schema.py
├── sample_data/                ← CSV seed data for local testing
│   ├── clients.csv
│   ├── portfolios.csv
│   └── assets.csv
├── requirements.txt
└── README.md
```

## Skills Demonstrated

- **ADLS Gen2**: Bronze/Silver/Gold medallion architecture, ACL-based governance
- **Azure Data Factory**: Parameterised pipelines, watermark-based incremental load, Data Flows
- **Azure Synapse Analytics**: Dedicated SQL pool DDL, HASH/REPLICATE distribution, partitioning, columnstore
- **Dimensional Modelling**: Star schema design, SCD Type 2, surrogate keys
- **Financial Domain**: Wealth management KPIs (AUM, unrealised P&L, performance attribution)
- **Sole Engineering**: End-to-end ownership — architecture → implementation → governance
