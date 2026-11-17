-- =====================================================================
-- 00_data_quality.sql
-- Data-quality gate. Every row is one check; `failures` must be 0.
-- src/check_data_quality.py runs this after the load and stops the
-- pipeline if any check fails, so no chart is ever built on bad data.
-- =====================================================================

-- name: data_quality_checks
SELECT 'sessions without any event' AS check_name, COUNT(*) AS failures
FROM   sessions s
WHERE  NOT EXISTS (SELECT 1 FROM events e WHERE e.session_id = s.session_id)

UNION ALL
SELECT 'events pointing to unknown session', COUNT(*)
FROM   events e
WHERE  NOT EXISTS (SELECT 1 FROM sessions s WHERE s.session_id = e.session_id)

UNION ALL
SELECT 'duplicate funnel-step events', COUNT(*)
FROM  (SELECT session_id, event_name FROM events GROUP BY 1, 2 HAVING COUNT(*) > 1)

UNION ALL  -- reaching step N requires steps 1..N-1
SELECT 'sessions with skipped steps', COUNT(*)
FROM  (SELECT e.session_id
       FROM   events e JOIN funnel_steps f ON f.event_name = e.event_name
       GROUP BY e.session_id
       HAVING COUNT(*) <> MAX(e.step_number))

UNION ALL
SELECT 'out-of-order step timestamps', COUNT(*)
FROM  (SELECT event_ts,
              LAG(event_ts) OVER (PARTITION BY session_id ORDER BY step_number, event_ts) AS prev_ts
       FROM   events)
WHERE  event_ts < prev_ts

UNION ALL
SELECT 'orders without an order_placed event', COUNT(*)
FROM   orders o
WHERE  NOT EXISTS (SELECT 1 FROM events e
                   WHERE e.session_id = o.session_id AND e.event_name = 'order_placed')

UNION ALL
SELECT 'cart sessions without a cart row', COUNT(*)
FROM   vw_session_funnel
WHERE  furthest_step >= 2 AND cart_subtotal IS NULL

UNION ALL
SELECT 'negative or zero money values', COUNT(*)
FROM   carts
WHERE  cart_subtotal <= 0 OR order_total <= 0
   OR  delivery_fee < 0 OR service_fee < 0 OR small_order_fee < 0 OR discount_amount < 0

UNION ALL  -- order_total must reconcile to its parts (to the paisa)
SELECT 'order_total does not reconcile', COUNT(*)
FROM   carts
WHERE  ABS(cart_subtotal + delivery_fee + service_fee + small_order_fee - discount_amount - order_total) > 0.01

UNION ALL  -- business rule: small-cart fee only below the INR 199 threshold
SELECT 'small-cart fee charged at or above INR 199', COUNT(*)
FROM   carts
WHERE  small_order_fee > 0 AND cart_subtotal >= 199

UNION ALL
SELECT 'order value differs from cart value', COUNT(*)
FROM   orders o JOIN carts c ON c.session_id = o.session_id
WHERE  ABS(o.order_total - c.order_total) > 0.01;
