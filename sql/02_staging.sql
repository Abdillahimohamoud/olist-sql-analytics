-- ============================================================================
-- OLIST PROJECT: STAGING LAYER
-- File:    sql/02_staging.sql
-- Purpose: Clean and shape the raw tables into four reusable views.
--          Staging applies NO business filters; revenue rules come later.
-- Run:     After the data is loaded and before files 03, 04 and 05.
-- Safe to re-run (CREATE OR REPLACE VIEW).
-- ============================================================================

USE olist;

-- ----------------------------------------------------------------------------
-- 1. stg_orders
-- Grain:    one row = one order.
-- Adds:     order_month ('YYYY-MM') for monthly analysis, and the flag
--           is_revenue_order (1 = delivered). The revenue rule lives in this
--           one flag instead of being hidden in WHERE clauses (decision D2).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW stg_orders AS
SELECT
    order_id,
    customer_id,
    order_status,
    order_purchase_timestamp,
    DATE_FORMAT(order_purchase_timestamp, '%Y-%m') AS order_month,
    CASE
        WHEN order_status = 'delivered' THEN 1
        ELSE 0
    END AS is_revenue_order
FROM orders;

-- ----------------------------------------------------------------------------
-- 2. stg_items
-- Grain:    one row = one UNIT of a product within an order (the source has
--           no quantity column, so 3 units of a product are 3 rows).
-- Use:      the base for all revenue: SUM(price). Freight is kept separately.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW stg_items AS
SELECT
    order_id,
    order_item_id,
    product_id,
    seller_id,
    price,
    freight_value
FROM order_items;

-- ----------------------------------------------------------------------------
-- 3. stg_payments
-- Grain:    one row = one ORDER (pre-aggregated from payment rows).
-- Why:      payments are stored per payment, items per unit. Joining them
--           directly repeats each item once per payment (fan-out) and inflates
--           SUM(price). Aggregating to order grain first prevents that.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW stg_payments AS
SELECT
    order_id,
    SUM(payment_value) AS total_paid,
    COUNT(*)           AS payment_rows
FROM order_payments
GROUP BY order_id;

-- ----------------------------------------------------------------------------
-- 4. stg_products
-- Grain:    one row = one product.
-- Category: English name if a translation exists, else the Portuguese name
--           (13 products), else 'unknown' (610 products with no category).
-- LEFT JOIN keeps every product; an INNER JOIN would silently drop products
-- and their revenue. category_translation has a unique key, so no fan-out.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW stg_products AS
SELECT
    p.product_id,
    COALESCE(
        ct.product_category_name_english,
        p.product_category_name,
        'unknown'
    ) AS category_english
FROM products p
LEFT JOIN category_translation ct
    ON p.product_category_name = ct.product_category_name;


-- ============================================================================
-- VALIDATION: every staging view must reconcile with its source.
-- Expected values are read from the source tables, not typed in by hand.
-- Every row must say OK. Any FAIL: stop and find out why before continuing.
-- ============================================================================
SELECT
    check_name,
    actual_value,
    expected_value,
    IF(actual_value = expected_value, 'OK', 'FAIL') AS result
FROM (
    SELECT 'stg_orders rows' AS check_name,
           (SELECT COUNT(*) FROM stg_orders) AS actual_value,
           (SELECT COUNT(*) FROM orders)     AS expected_value

    UNION ALL
    SELECT 'stg_items rows',
           (SELECT COUNT(*) FROM stg_items),
           (SELECT COUNT(*) FROM order_items)

    UNION ALL
    SELECT 'stg_items SUM(price)',
           (SELECT SUM(price) FROM stg_items),
           (SELECT SUM(price) FROM order_items)

    UNION ALL
    SELECT 'stg_payments rows = orders with payments',
           (SELECT COUNT(*) FROM stg_payments),
           (SELECT COUNT(DISTINCT order_id) FROM order_payments)

    UNION ALL
    SELECT 'stg_payments SUM(total_paid)',
           (SELECT SUM(total_paid) FROM stg_payments),
           (SELECT SUM(payment_value) FROM order_payments)

    UNION ALL
    SELECT 'payment_rows adds up to source rows',
           (SELECT SUM(payment_rows) FROM stg_payments),
           (SELECT COUNT(*) FROM order_payments)

    UNION ALL
    SELECT 'stg_products rows',
           (SELECT COUNT(*) FROM stg_products),
           (SELECT COUNT(*) FROM products)

    UNION ALL
    SELECT 'revenue-order flag = delivered orders',
           (SELECT SUM(is_revenue_order) FROM stg_orders),
           (SELECT COUNT(*) FROM orders WHERE order_status = 'delivered')

    UNION ALL
    SELECT 'unknown category = NULL category',
           (SELECT COUNT(*) FROM stg_products WHERE category_english = 'unknown'),
           (SELECT COUNT(*) FROM products WHERE product_category_name IS NULL)
) AS checks;
