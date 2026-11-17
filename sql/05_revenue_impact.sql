-- =====================================================================
-- 05_revenue_impact.sql
-- Q: How much money is each leak costing, and what is a fix worth?
--
-- Method (per opportunity):
--   affected     = sessions reaching the step in the problem segment
--   excess_rate  = segment exit rate - benchmark exit rate
--   extra_orders = affected * excess_rate * downstream conversion
--                  (a user saved at step N must still complete N+1..8)
--   value        = extra_orders * avg order total of that segment
--   Scenarios: full gap closure (ceiling) and 30% closure (planning case).
--   Annualised = 6-month window * (365 / 183).
--   All money in INR. GMV = what the customer pays. Platform revenue =
--   restaurant/merchant commission + fees collected - coupon discount
--   (see vw_session_funnel.platform_revenue), the number finance cares about.
-- =====================================================================

-- name: abandoned_value_by_step
SELECT  exit_step,
        furthest_step                                         AS step_number,
        COUNT(*)                                              AS abandoned_carts,
        ROUND(SUM(abandoned_value), 0)                        AS abandoned_gmv_6m_inr,
        ROUND(SUM(abandoned_value) * 365.0 / 183, 0)          AS abandoned_gmv_annualised_inr,
        ROUND(100.0 * SUM(abandoned_value) / SUM(SUM(abandoned_value)) OVER (), 1) AS share_of_abandoned_gmv_pct
FROM    vw_session_funnel
WHERE   abandoned_cart = 1
GROUP BY exit_step, furthest_step
ORDER BY abandoned_gmv_6m_inr DESC;


-- name: opportunity_sizing
WITH v AS (SELECT * FROM vw_session_funnel),

-- 1) Fee shock at Order Review: fees >= 15% of basket vs < 10% benchmark
fee AS (
    SELECT  'Fee shock'                                                     AS opportunity,
            'Order Review'                                                  AS step,
            'Fees >= 15% of basket'                                         AS problem_segment,
            'Fees < 10% of basket'                                          AS benchmark_segment,
            SUM(CASE WHEN fee_ratio >= 0.15 THEN 1 ELSE 0 END)             AS affected,
            1.0 * SUM(CASE WHEN fee_ratio >= 0.15 AND furthest_step = 6 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN fee_ratio >= 0.15 THEN 1 ELSE 0 END)       AS segment_rate,
            1.0 * SUM(CASE WHEN fee_ratio <  0.10 AND furthest_step = 6 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN fee_ratio <  0.10 THEN 1 ELSE 0 END)       AS benchmark_rate,
            1.0 * SUM(CASE WHEN fee_ratio >= 0.15 AND converted = 1 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN fee_ratio >= 0.15 AND furthest_step >= 7 THEN 1 ELSE 0 END) AS downstream_cvr,
            AVG(CASE WHEN fee_ratio >= 0.15 THEN order_total END)          AS avg_value,
            AVG(CASE WHEN fee_ratio >= 0.15 THEN platform_revenue END)   AS avg_revenue
    FROM v WHERE furthest_step >= 6
),

-- 2) Failed promo codes at Order Review vs carts with no promo
promo AS (
    SELECT  'Failed coupon codes',
            'Order Review',
            'Coupon failed',
            'No coupon entered',
            SUM(CASE WHEN promo_status LIKE 'Failed%' THEN 1 ELSE 0 END),
            1.0 * SUM(CASE WHEN promo_status LIKE 'Failed%' AND furthest_step = 6 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN promo_status LIKE 'Failed%' THEN 1 ELSE 0 END),
            1.0 * SUM(CASE WHEN promo_status = 'No Promo' AND furthest_step = 6 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN promo_status = 'No Promo' THEN 1 ELSE 0 END),
            1.0 * SUM(CASE WHEN promo_status LIKE 'Failed%' AND converted = 1 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN promo_status LIKE 'Failed%' AND furthest_step >= 7 THEN 1 ELSE 0 END),
            AVG(CASE WHEN promo_status LIKE 'Failed%' THEN order_total END),
            AVG(CASE WHEN promo_status LIKE 'Failed%' THEN platform_revenue END)
    FROM v WHERE furthest_step >= 6
),

-- 3) Login wall at Checkout Start: new web users vs new app users
login AS (
    SELECT  'Forced sign-up (no guest checkout)',
            'Checkout Start',
            'New users on web',
            'New users on app',
            SUM(CASE WHEN is_new_user = 1 AND platform LIKE '%Web' THEN 1 ELSE 0 END),
            1.0 * SUM(CASE WHEN is_new_user = 1 AND platform LIKE '%Web' AND furthest_step = 4 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN is_new_user = 1 AND platform LIKE '%Web' THEN 1 ELSE 0 END),
            1.0 * SUM(CASE WHEN is_new_user = 1 AND platform LIKE '%App' AND furthest_step = 4 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN is_new_user = 1 AND platform LIKE '%App' THEN 1 ELSE 0 END),
            1.0 * SUM(CASE WHEN is_new_user = 1 AND platform LIKE '%Web' AND converted = 1 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN is_new_user = 1 AND platform LIKE '%Web' AND furthest_step >= 5 THEN 1 ELSE 0 END),
            AVG(CASE WHEN is_new_user = 1 AND platform LIKE '%Web' THEN order_total END),
            AVG(CASE WHEN is_new_user = 1 AND platform LIKE '%Web' THEN platform_revenue END)
    FROM v WHERE furthest_step >= 4
),

-- 4) Payment friction on mobile web vs native apps
pay AS (
    SELECT  'Mobile-web payment friction',
            'Payment',
            'Mobile Web',
            'iOS + Android App',
            SUM(CASE WHEN platform = 'Mobile Web' THEN 1 ELSE 0 END),
            1.0 * SUM(CASE WHEN platform = 'Mobile Web' AND furthest_step = 7 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN platform = 'Mobile Web' THEN 1 ELSE 0 END),
            1.0 * SUM(CASE WHEN platform IN ('iOS App', 'Android App') AND furthest_step = 7 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN platform IN ('iOS App', 'Android App') THEN 1 ELSE 0 END),
            1.0,                                           -- payment is the last step
            AVG(CASE WHEN platform = 'Mobile Web' THEN order_total END),
            AVG(CASE WHEN platform = 'Mobile Web' THEN platform_revenue END)
    FROM v WHERE furthest_step >= 7
),

-- 5) Long ETAs at Delivery Details: 50+ min vs < 40 min
eta AS (
    SELECT  'Long delivery ETAs',
            'Delivery Details',
            'ETA 50+ min',
            'ETA < 40 min',
            SUM(CASE WHEN delivery_eta_min >= 50 THEN 1 ELSE 0 END),
            1.0 * SUM(CASE WHEN delivery_eta_min >= 50 AND furthest_step = 5 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN delivery_eta_min >= 50 THEN 1 ELSE 0 END),
            1.0 * SUM(CASE WHEN delivery_eta_min <  40 AND furthest_step = 5 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN delivery_eta_min <  40 THEN 1 ELSE 0 END),
            1.0 * SUM(CASE WHEN delivery_eta_min >= 50 AND converted = 1 THEN 1 ELSE 0 END)
                / SUM(CASE WHEN delivery_eta_min >= 50 AND furthest_step >= 6 THEN 1 ELSE 0 END),
            AVG(CASE WHEN delivery_eta_min >= 50 THEN order_total END),
            AVG(CASE WHEN delivery_eta_min >= 50 THEN platform_revenue END)
    FROM v WHERE furthest_step >= 5
),

opps AS (
    SELECT * FROM fee   UNION ALL SELECT * FROM promo UNION ALL
    SELECT * FROM login UNION ALL SELECT * FROM pay   UNION ALL SELECT * FROM eta
)
SELECT  opportunity,
        step,
        problem_segment,
        benchmark_segment,
        affected                                                       AS sessions_affected_6m,
        ROUND(100 * segment_rate, 1)                                   AS segment_exit_pct,
        ROUND(100 * benchmark_rate, 1)                                 AS benchmark_exit_pct,
        ROUND(100 * (segment_rate - benchmark_rate), 1)                AS excess_exit_pp,
        ROUND(segment_rate / benchmark_rate, 2)                        AS relative_risk,
        ROUND(100 * downstream_cvr, 1)                                 AS downstream_cvr_pct,
        ROUND(avg_value, 2)                                            AS avg_order_value_inr,
        ROUND(avg_revenue, 2)                                          AS avg_platform_revenue_inr,
        ROUND(affected * (segment_rate - benchmark_rate) * downstream_cvr, 0)              AS orders_recoverable_6m_full,
        ROUND(affected * (segment_rate - benchmark_rate) * downstream_cvr * avg_value
              * 365.0 / 183, 0)                                                            AS gmv_annual_full_closure_inr,
        ROUND(0.30 * affected * (segment_rate - benchmark_rate) * downstream_cvr * avg_value
              * 365.0 / 183, 0)                                                            AS gmv_annual_30pct_closure_inr,
        ROUND(affected * (segment_rate - benchmark_rate) * downstream_cvr * avg_revenue
              * 365.0 / 183, 0)                                                            AS revenue_annual_full_closure_inr,
        ROUND(0.30 * affected * (segment_rate - benchmark_rate) * downstream_cvr * avg_revenue
              * 365.0 / 183, 0)                                                            AS revenue_annual_30pct_closure_inr
FROM    opps
ORDER BY gmv_annual_full_closure_inr DESC;


-- name: abandoner_recovery_7d
-- "Abandoned" or just "deferred"? Share of abandoned carts whose user placed
-- an order (any session) within 7 days. Recovered carts are not lost GMV, so
-- this sets an upper bound on how much of the abandoned value is truly lost.
WITH ab AS (
    SELECT  session_id, user_id, session_start, furthest_step, exit_step, abandoned_value
    FROM    vw_session_funnel
    WHERE   abandoned_cart = 1
      AND   session_start <= DATETIME('2026-09-30 23:59:59', '-7 days')   -- full 7-day window only
),
back AS (
    SELECT  a.session_id,
            MIN(o.order_ts) AS next_order_ts
    FROM    ab a
    JOIN    orders o
      ON    o.user_id  = a.user_id
     AND    o.order_ts >  a.session_start
     AND    o.order_ts <= DATETIME(a.session_start, '+7 days')
    GROUP BY a.session_id
)
SELECT  a.exit_step,
        MIN(a.furthest_step)                                                  AS step_number,
        COUNT(*)                                                              AS abandoned_carts,
        SUM(CASE WHEN b.session_id IS NOT NULL THEN 1 ELSE 0 END)             AS ordered_within_7d,
        ROUND(100.0 * SUM(CASE WHEN b.session_id IS NOT NULL THEN 1 ELSE 0 END) / COUNT(*), 1) AS recovered_7d_pct,
        ROUND(AVG(CASE WHEN b.session_id IS NOT NULL
                       THEN (JULIANDAY(b.next_order_ts) - JULIANDAY(a.session_start)) * 24 END), 1) AS avg_hours_to_order,
        ROUND(SUM(CASE WHEN b.session_id IS NULL THEN a.abandoned_value ELSE 0 END), 0) AS unrecovered_value_inr
FROM    ab a
LEFT JOIN back b ON b.session_id = a.session_id
GROUP BY a.exit_step
UNION ALL
SELECT  'All', 99, COUNT(*),
        SUM(CASE WHEN b.session_id IS NOT NULL THEN 1 ELSE 0 END),
        ROUND(100.0 * SUM(CASE WHEN b.session_id IS NOT NULL THEN 1 ELSE 0 END) / COUNT(*), 1),
        ROUND(AVG(CASE WHEN b.session_id IS NOT NULL
                       THEN (JULIANDAY(b.next_order_ts) - JULIANDAY(a.session_start)) * 24 END), 1),
        ROUND(SUM(CASE WHEN b.session_id IS NULL THEN a.abandoned_value ELSE 0 END), 0)
FROM    ab a
LEFT JOIN back b ON b.session_id = a.session_id
ORDER BY step_number;
