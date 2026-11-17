"""
Regression tests for the analysis. Run after `python run_pipeline.py`:

    pytest -q

They check that the data is clean, that SQL and pandas agree on the headline
numbers, that the opportunity-sizing arithmetic is what the README says it is,
and that INR formatting follows Indian conventions (lakh / crore).
"""

import sqlite3
import sys
from pathlib import Path

import pandas as pd
import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "src"))

from check_data_quality import run_checks  # noqa: E402
from run_sql_analysis import load_queries  # noqa: E402
from viz_style import indian_group, inr  # noqa: E402

DB = ROOT / "data" / "hungrly.db"
pytestmark = pytest.mark.skipif(not DB.exists(), reason="run `python run_pipeline.py` first")


@pytest.fixture(scope="module")
def con():
    c = sqlite3.connect(DB)
    yield c
    c.close()


@pytest.fixture(scope="module")
def q(con):
    queries = load_queries()
    return lambda name: pd.read_sql_query(queries[name], con)


@pytest.fixture(scope="module")
def sessions(con):
    return pd.read_sql_query("SELECT * FROM vw_session_funnel", con)


def test_data_quality_gate_passes(con):
    checks = run_checks(con)
    assert len(checks) >= 10
    assert checks.failures.sum() == 0, checks[checks.failures > 0].to_string()


def test_funnel_is_monotonic(q):
    reach = q("funnel_overview").sessions_reached.tolist()
    assert reach == sorted(reach, reverse=True)


def test_headline_kpis_match_pandas(q, sessions):
    k = q("headline_kpis").iloc[0]
    carts = sessions[sessions.furthest_step >= 2]
    assert k.total_sessions == len(sessions)
    assert k.orders == sessions.converted.sum()
    assert k.cart_abandonment_pct == pytest.approx(100 * carts.abandoned_cart.mean(), abs=0.05)
    gmv = sessions.loc[sessions.converted == 1, "order_total"].sum()
    assert k.gmv_inr == pytest.approx(gmv, abs=1)


def test_order_review_is_worst_checkout_step(q):
    f = q("funnel_overview")
    checkout = f[f.step_number.between(3, 8)]
    assert checkout.loc[checkout.step_dropoff_pct.idxmax(), "step_label"] == "Payment"  # Order Review -> Payment
    exits = q("exit_screen_ranking")
    assert exits.loc[exits.abandoned_carts.idxmax(), "exit_step"] == "Order Review"


def test_abandoned_value_reconciles(q):
    by_step = q("abandoned_value_by_step").abandoned_gmv_6m_inr.sum()
    assert by_step == pytest.approx(q("headline_kpis").iloc[0].abandoned_gmv_inr, abs=10)


def test_opportunity_sizing_arithmetic(q):
    o = q("opportunity_sizing")
    recomputed = (o.sessions_affected_6m * o.excess_exit_pp / 100 * o.downstream_cvr_pct / 100
                  * o.avg_order_value_inr * 365 / 183)
    pd.testing.assert_series_equal(recomputed.round(-3), o.gmv_annual_full_closure_inr.round(-3),
                                   check_names=False, rtol=0.01)
    assert (o.gmv_annual_30pct_closure_inr <= o.gmv_annual_full_closure_inr).all()
    assert (o.revenue_annual_full_closure_inr < o.gmv_annual_full_closure_inr).all()


def test_recovery_rate_is_a_share(q):
    r = q("abandoner_recovery_7d")
    assert r.recovered_7d_pct.between(0, 100).all()
    total = r[r.exit_step == "All"].iloc[0]
    assert total.abandoned_carts == r[r.exit_step != "All"].abandoned_carts.sum()


@pytest.mark.parametrize("value, expected", [
    (999, "999"), (12_345, "12,345"), (1_23_456, "1,23,456"), (12_34_56_789, "12,34,56,789"),
])
def test_indian_grouping(value, expected):
    assert indian_group(value) == expected


@pytest.mark.parametrize("value, expected", [
    (45_300, "₹45,300"), (17_41_533, "₹17.4 L"), (1_81_00_000, "₹1.81 Cr"),
])
def test_inr_compact(value, expected):
    assert inr(value) == expected
