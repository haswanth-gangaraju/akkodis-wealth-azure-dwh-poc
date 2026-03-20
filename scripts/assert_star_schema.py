"""
assert_star_schema.py — Validate referential integrity and data quality
of the star schema CSV files (local testing without Synapse).

Run:
  python scripts/generate_sample_data.py  # generate data first
  python scripts/assert_star_schema.py
"""
import csv
import sys
from pathlib import Path


def load_csv(path):
    with open(path, newline="") as f:
        return list(csv.DictReader(f))


def assert_condition(name, condition, detail=""):
    if condition:
        print(f"  PASS  {name}")
    else:
        print(f"  FAIL  {name}" + (f" — {detail}" if detail else ""))
        return False
    return True


def main():
    data_dir = Path("sample_data")
    if not data_dir.exists():
        print("ERROR: sample_data/ not found. Run generate_sample_data.py first.")
        sys.exit(1)

    clients      = load_csv(data_dir / "clients.csv")
    portfolios   = load_csv(data_dir / "portfolios.csv")
    assets       = load_csv(data_dir / "assets.csv")
    holdings     = load_csv(data_dir / "holdings.csv")
    transactions = load_csv(data_dir / "transactions.csv")

    client_ids    = {r["client_id"]    for r in clients}
    portfolio_ids = {r["portfolio_id"] for r in portfolios}
    asset_ids     = {r["asset_id"]     for r in assets}

    print("\n=== Star Schema Assertions ===\n")
    failures = 0

    # --- Dimension integrity ---
    print("[ Dimension Tables ]")
    ok = assert_condition("clients.csv non-empty",    len(clients) > 0)
    failures += 0 if ok else 1
    ok = assert_condition("portfolios.csv non-empty", len(portfolios) > 0)
    failures += 0 if ok else 1
    ok = assert_condition("assets.csv non-empty",     len(assets) > 0)
    failures += 0 if ok else 1

    # Client IDs unique
    ok = assert_condition("client_id unique",    len(client_ids) == len(clients))
    failures += 0 if ok else 1
    ok = assert_condition("portfolio_id unique", len(portfolio_ids) == len(portfolios))
    failures += 0 if ok else 1
    ok = assert_condition("asset_id unique",     len(asset_ids) == len(assets))
    failures += 0 if ok else 1

    # Allowed values
    valid_risk   = {"Conservative", "Moderate", "Aggressive"}
    bad_risk = [r for r in clients if r["risk_profile"] not in valid_risk]
    ok = assert_condition("risk_profile allowed values", len(bad_risk) == 0,
                          f"{len(bad_risk)} rows with invalid risk_profile")
    failures += 0 if ok else 1

    valid_ac = {"Equity", "Fixed Income", "Cash", "Alternative"}
    bad_ac = [r for r in assets if r["asset_class"] not in valid_ac]
    ok = assert_condition("asset_class allowed values", len(bad_ac) == 0,
                          f"{len(bad_ac)} rows with invalid asset_class")
    failures += 0 if ok else 1

    # --- Holdings referential integrity ---
    print("\n[ Holdings — Referential Integrity ]")
    dangling_portfolio = [r for r in holdings if r["portfolio_id"] not in portfolio_ids]
    ok = assert_condition("holdings -> portfolio FK", len(dangling_portfolio) == 0,
                          f"{len(dangling_portfolio)} rows with unknown portfolio_id")
    failures += 0 if ok else 1

    dangling_asset = [r for r in holdings if r["asset_id"] not in asset_ids]
    ok = assert_condition("holdings -> asset FK", len(dangling_asset) == 0,
                          f"{len(dangling_asset)} rows with unknown asset_id")
    failures += 0 if ok else 1

    # Numeric sanity
    bad_mv = [r for r in holdings if float(r.get("market_value", 0)) < 0]
    ok = assert_condition("market_value >= 0", len(bad_mv) == 0,
                          f"{len(bad_mv)} rows with negative market_value")
    failures += 0 if ok else 1

    # --- Transactions referential integrity ---
    print("\n[ Transactions — Referential Integrity ]")
    dangling_txn_portfolio = [r for r in transactions if r["portfolio_id"] not in portfolio_ids]
    ok = assert_condition("transactions -> portfolio FK", len(dangling_txn_portfolio) == 0,
                          f"{len(dangling_txn_portfolio)} rows with unknown portfolio_id")
    failures += 0 if ok else 1

    dangling_txn_client = [r for r in transactions if r["client_id"] not in client_ids]
    ok = assert_condition("transactions -> client FK", len(dangling_txn_client) == 0,
                          f"{len(dangling_txn_client)} rows with unknown client_id")
    failures += 0 if ok else 1

    valid_txn_types = {"Buy", "Sell", "Dividend", "Fee"}
    bad_txn_type = [r for r in transactions if r["txn_type"] not in valid_txn_types]
    ok = assert_condition("txn_type allowed values", len(bad_txn_type) == 0,
                          f"{len(bad_txn_type)} rows with invalid txn_type")
    failures += 0 if ok else 1

    # net_value = gross - commission - tax
    bad_net = []
    for r in transactions:
        gross = float(r.get("gross_value", 0))
        comm  = float(r.get("commission", 0))
        tax   = float(r.get("tax", 0))
        net   = float(r.get("net_value", 0))
        if abs((gross - comm - tax) - net) > 0.01:
            bad_net.append(r)
    ok = assert_condition("net_value = gross - commission - tax", len(bad_net) == 0,
                          f"{len(bad_net)} rows with inconsistent net_value")
    failures += 0 if ok else 1

    print(f"\n=== Result: {0 if failures == 0 else failures} assertion(s) failed ===\n")
    sys.exit(0 if failures == 0 else 1)


if __name__ == "__main__":
    main()
