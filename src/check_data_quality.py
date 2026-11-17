"""
Data-quality gate: run every check in sql/00_data_quality.sql against
data/hungrly.db and exit with an error if any check has failures.

Run:  python src/check_data_quality.py
"""

import sqlite3
import sys
from pathlib import Path

import pandas as pd

ROOT = Path(__file__).resolve().parents[1]
DB = ROOT / "data" / "hungrly.db"
SQL = ROOT / "sql" / "00_data_quality.sql"


def run_checks(con: sqlite3.Connection) -> pd.DataFrame:
    text = SQL.read_text(encoding="utf-8")
    query = text.split("-- name: data_quality_checks", 1)[1].strip().rstrip(";")
    return pd.read_sql_query(query, con)


def main() -> int:
    con = sqlite3.connect(DB)
    checks = run_checks(con)
    con.close()
    for _, r in checks.iterrows():
        mark = "PASS" if r.failures == 0 else "FAIL"
        print(f"  [{mark}] {r.check_name:<45} {r.failures:>8,}")
    failed = checks[checks.failures > 0]
    if len(failed):
        print(f"\n{len(failed)} data-quality check(s) failed. Fix the data before analysing it.")
        return 1
    print(f"\nAll {len(checks)} data-quality checks passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
