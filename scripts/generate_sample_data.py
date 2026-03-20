"""
generate_sample_data.py — Generate CSV seed data for local testing.

Produces:
  sample_data/clients.csv
  sample_data/portfolios.csv
  sample_data/assets.csv
  sample_data/holdings.csv
  sample_data/transactions.csv

Usage:
  python scripts/generate_sample_data.py --clients 20 --portfolios 60 --days 30
"""
import csv
import random
import argparse
from datetime import date, timedelta
from pathlib import Path

RISK_PROFILES  = ["Conservative", "Moderate", "Aggressive"]
CLIENT_TYPES   = ["Individual", "Institutional", "Trust", "Charity"]
PORTFOLIO_TYPES = ["Discretionary", "Advisory", "ISA", "SIPP", "GIA"]
STRATEGIES     = ["Balanced", "Growth", "Income", "Capital Preservation"]
BENCHMARKS     = ["MSCI World", "FTSE All-Share", "FTSE 100", "Bloomberg Aggregate"]
JURISDICTIONS  = ["GB", "IE", "CH", "LU", "SG", "US"]
ASSET_CLASSES  = ["Equity", "Fixed Income", "Cash", "Alternative"]
SECTORS        = ["Technology", "Healthcare", "Financials", "Energy", "Consumer Staples", "Industrials", "Real Estate"]
GEOGRAPHIES    = ["United Kingdom", "United States", "Europe", "Asia Pacific", "Emerging Markets", "Global"]
TXN_TYPES      = ["Buy", "Sell", "Dividend", "Fee"]

MANAGER_NAMES = [
    "James Harrington", "Sophia Clarke", "Oliver Bennett",
    "Emily Watson", "William Ashford", "Charlotte Pemberton"
]


def gen_clients(n):
    rows = []
    for i in range(1, n + 1):
        rows.append({
            "client_id":       f"CLT{i:04d}",
            "client_name":     f"Client {i:04d}",
            "client_type":     random.choice(CLIENT_TYPES),
            "risk_profile":    random.choice(RISK_PROFILES),
            "jurisdiction":    random.choice(JURISDICTIONS),
            "relationship_mgr": random.choice(MANAGER_NAMES),
            "onboarding_date": date(random.randint(2015, 2023), random.randint(1, 12), 1).isoformat(),
        })
    return rows


def gen_portfolios(n, client_ids):
    rows = []
    for i in range(1, n + 1):
        rows.append({
            "portfolio_id":   f"PRT{i:05d}",
            "portfolio_name": f"Portfolio {i:05d}",
            "portfolio_type": random.choice(PORTFOLIO_TYPES),
            "benchmark":      random.choice(BENCHMARKS),
            "currency":       "GBP",
            "strategy":       random.choice(STRATEGIES),
            "inception_date": date(random.randint(2016, 2024), random.randint(1, 12), 1).isoformat(),
            "client_id":      random.choice(client_ids),
            "is_active":      1,
        })
    return rows


def gen_assets(n=30):
    rows = []
    for i in range(1, n + 1):
        ac = random.choice(ASSET_CLASSES)
        rows.append({
            "asset_id":       f"GB{i:010d}",  # ISIN-style
            "asset_name":     f"Asset {i:03d} {ac} Fund",
            "asset_class":    ac,
            "sub_asset_class": f"Sub {ac}",
            "sector":         random.choice(SECTORS) if ac == "Equity" else "",
            "geography":      random.choice(GEOGRAPHIES),
            "currency":       "GBP",
            "exchange":       random.choice(["LSE", "NYSE", "EURONEXT", ""]),
            "is_liquid":      1,
        })
    return rows


def gen_holdings(portfolio_ids, asset_ids, start_date, days):
    rows = []
    d = start_date
    for _ in range(days):
        for pid in random.sample(portfolio_ids, min(len(portfolio_ids), 20)):
            for aid in random.sample(asset_ids, min(len(asset_ids), 8)):
                units = round(random.uniform(100, 10000), 2)
                price = round(random.uniform(5.0, 500.0), 4)
                mv    = round(units * price, 2)
                cost  = round(mv * random.uniform(0.7, 1.3), 2)
                rows.append({
                    "valuation_date":  d.isoformat(),
                    "portfolio_id":    pid,
                    "asset_id":        aid,
                    "units_held":      units,
                    "market_price":    price,
                    "market_value":    mv,
                    "book_cost":       cost,
                    "currency":        "GBP",
                    "fx_rate_to_gbp":  1.0,
                    "load_batch_id":   f"BATCH_{d.isoformat()}",
                })
        d += timedelta(days=1)
    return rows


def gen_transactions(portfolio_ids, asset_ids, client_ids, start_date, days):
    rows = []
    d = start_date
    for _ in range(days):
        for _ in range(random.randint(3, 10)):
            txn_type = random.choice(TXN_TYPES)
            qty   = round(random.uniform(10, 500), 2) if txn_type in ("Buy", "Sell") else 0
            price = round(random.uniform(5.0, 500.0), 4) if txn_type in ("Buy", "Sell") else 0
            gross = round(qty * price, 2)
            comm  = round(gross * 0.001, 2)  # 0.1% commission
            tax   = round(gross * 0.005, 2) if txn_type == "Buy" else 0  # stamp duty
            rows.append({
                "txn_date":       d.isoformat(),
                "settlement_date": (d + timedelta(days=2)).isoformat(),
                "client_id":      random.choice(client_ids),
                "portfolio_id":   random.choice(portfolio_ids),
                "asset_id":       random.choice(asset_ids),
                "txn_type":       txn_type,
                "quantity":       qty,
                "price":          price,
                "gross_value":    gross,
                "commission":     comm,
                "tax":            tax,
                "net_value":      round(gross - comm - tax, 2),
                "currency":       "GBP",
                "fx_rate_to_gbp": 1.0,
                "source_system":  "portfolio_mgmt",
                "load_batch_id":  f"BATCH_{d.isoformat()}",
            })
        d += timedelta(days=1)
    return rows


def write_csv(path, rows):
    if not rows:
        return
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=rows[0].keys())
        writer.writeheader()
        writer.writerows(rows)
    print(f"  Wrote {len(rows):,} rows -> {path}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--clients",    type=int, default=20)
    parser.add_argument("--portfolios", type=int, default=60)
    parser.add_argument("--days",       type=int, default=30)
    args = parser.parse_args()

    out = Path("sample_data")
    start = date.today() - timedelta(days=args.days)

    clients    = gen_clients(args.clients)
    client_ids = [c["client_id"] for c in clients]

    portfolios    = gen_portfolios(args.portfolios, client_ids)
    portfolio_ids = [p["portfolio_id"] for p in portfolios]

    assets    = gen_assets(30)
    asset_ids = [a["asset_id"] for a in assets]

    holdings     = gen_holdings(portfolio_ids, asset_ids, start, args.days)
    transactions = gen_transactions(portfolio_ids, asset_ids, client_ids, start, args.days)

    write_csv(out / "clients.csv",      clients)
    write_csv(out / "portfolios.csv",   portfolios)
    write_csv(out / "assets.csv",       assets)
    write_csv(out / "holdings.csv",     holdings)
    write_csv(out / "transactions.csv", transactions)

    print("Done.")


if __name__ == "__main__":
    main()
