-- ============================================================================
-- OLIST PROJECT: DATA PROFILING
-- File:       sql/01_profiling.sql
-- Depends on: the 7 raw tables only (no views)
-- Purpose:    Look at the data before building anything. Each finding feeds a
--             decision in docs/decisions.md. Nothing is cleaned or deleted here.
-- ============================================================================

USE olist;

-- ----------------------------------------------------------------------------
-- A1. Order status distribution and share of all orders.
-- SUM(COUNT(*)) OVER () is a window function: the GROUP BY runs first, then
-- the window sums the grouped counts to give the grand total.
-- ----------------------------------------------------------------------------
SELECT
    order_status,
    COUNT(*) AS total_orders,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS percentage_of_orders
FROM orders
GROUP BY order_status
ORDER BY total_orders DESC;
-- Finding: 96,478 of 99,441 orders (97.02%) are delivered. The rest are shipped
-- (1.11%), canceled (0.63%), unavailable (0.61%) and small groups (invoiced,
-- processing, created, approved). Decision needed: which statuses count as
-- revenue (D2).

-- ----------------------------------------------------------------------------
-- A2a. First and last order dates.
-- ----------------------------------------------------------------------------
SELECT
    MIN(order_purchase_timestamp) AS first_order,
    MAX(order_purchase_timestamp) AS last_order
FROM orders;

-- A2b. Orders per month. Months with no orders do not appear at all.
SELECT
    DATE_FORMAT(order_purchase_timestamp, '%Y-%m') AS order_month,
    COUNT(*) AS total_orders
FROM orders
GROUP BY DATE_FORMAT(order_purchase_timestamp, '%Y-%m')
ORDER BY order_month;
-- Finding: orders run from 2016-09-04 to 2018-10-17. Edge months are too sparse
-- to compare: 2016-09 (4 orders), 2016-12 (1), 2018-09 (16), 2018-10 (4);
-- 2016-10 has only 324. November 2016 has no orders, so it is missing from the
-- output. LAG would then compare December 2016 with October 2016. From 2017-01
-- (800 orders) to 2018-08 (6,512) volume is continuous. Proposed window for
-- time-based analysis: 2017-01 to 2018-08 (D3).

-- ----------------------------------------------------------------------------
-- A3. Item revenue by order status.
-- LEFT JOIN keeps orders that have no items, so orders_with_items shows how
-- many orders in each status actually have items.
-- ----------------------------------------------------------------------------
SELECT
    o.order_status,
    COUNT(DISTINCT o.order_id)  AS total_orders,
    COUNT(DISTINCT oi.order_id) AS orders_with_items,
    ROUND(SUM(oi.price), 2)     AS item_revenue,
    ROUND(SUM(oi.price) * 100.0 / SUM(SUM(oi.price)) OVER (), 2) AS pct_of_item_revenue
FROM orders o
LEFT JOIN order_items oi ON o.order_id = oi.order_id
GROUP BY o.order_status
ORDER BY item_revenue DESC;
-- Finding: delivered orders carry 13,221,498.11 of 13,591,643.70 item revenue
-- (97.28%). Non-delivered orders carry 370,145.59 (2.72%); canceled orders alone
-- carry 95,235.27 (461 canceled orders have items). Counting them would
-- overstate revenue. 'unavailable' has 609 orders but only 6 have items, and
-- 'created' has 5 orders with none.

-- ----------------------------------------------------------------------------
-- A4. Price and freight sanity check.
-- ----------------------------------------------------------------------------
SELECT
    MIN(price)                AS minimum_price,
    MAX(price)                AS maximum_price,
    ROUND(AVG(price), 2)      AS average_price,
    SUM(price = 0)            AS zero_price_rows,
    MIN(freight_value)        AS minimum_freight,
    MAX(freight_value)        AS maximum_freight,
    ROUND(AVG(freight_value), 2) AS average_freight,
    SUM(freight_value = 0)    AS zero_freight_rows
FROM order_items;
-- Finding: price ranges from 0.85 to 6,735.00 (average 120.65), no zero prices.
-- Freight ranges from 0.00 to 409.68 (average 19.99); 383 rows have zero
-- freight, possibly free shipping (not confirmed by the data). No cleaning needed.

-- ----------------------------------------------------------------------------
-- A5. Payment types and values.
-- ----------------------------------------------------------------------------
SELECT
    payment_type,
    COUNT(*)                        AS payment_rows,
    ROUND(SUM(payment_value), 2)    AS total_payment_value,
    ROUND(AVG(payment_value), 2)    AS average_payment,
    SUM(payment_value = 0)          AS zero_value_rows
FROM order_payments
GROUP BY payment_type
ORDER BY total_payment_value DESC;
-- Finding: credit card dominates (76,795 rows, 12,542,084.19), then boleto
-- (19,784), voucher (5,775 rows, 379,436.87) and debit card (1,529). 9 rows have
-- zero value (6 voucher, 3 'not_defined'). Zero rows do not change any SUM, but
-- they do count in payment_rows (D4). Payments include vouchers and freight, so
-- payment totals will not equal item revenue.

-- ----------------------------------------------------------------------------
-- A6. Delivered orders without a delivery date.
-- ----------------------------------------------------------------------------
SELECT
    COUNT(*) AS delivered_orders,
    SUM(order_delivered_customer_date IS NULL) AS delivered_without_delivery_date
FROM orders
WHERE order_status = 'delivered';
-- Finding: 8 of 96,478 delivered orders have no delivery date. No effect on
-- revenue, but they would distort any delivery-time metric, so do not use
-- delivery dates for them.

-- ============================================================================
-- END OF FILE 01. Next: sql/02_staging.sql
-- ============================================================================
