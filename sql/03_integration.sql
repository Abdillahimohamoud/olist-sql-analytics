-- ============================================================================
-- OLIST PROJECT: INTEGRATION
-- File:       sql/03_integration.sql
-- Depends on: 02_staging.sql (the stg_* views must exist)
-- Purpose:    Join the staging views and dimension tables into one
--             item-level table, and prove that the joins are safe.
-- ============================================================================

USE olist;

-- ============================================================================
-- PART A: ORPHAN CHECKS (child-to-parent anti-joins)
--
-- An orphan is a child row with no matching parent row. If there are none,
-- an INNER JOIN from child to parent loses no rows.
-- Pattern: child LEFT JOIN parent ... WHERE parent.key IS NULL.
-- The IS NULL test is on the parent's key, which cannot be NULL in a real match.
-- ============================================================================

-- A1. Items whose order does not exist in orders.
SELECT COUNT(*) AS items_without_order
FROM stg_items i
LEFT JOIN stg_orders o ON o.order_id = i.order_id
WHERE o.order_id IS NULL;
-- Finding: 0. Every item belongs to an existing order.

-- A2. Items whose product does not exist in products.
SELECT COUNT(*) AS items_without_product
FROM stg_items i
LEFT JOIN stg_products p ON p.product_id = i.product_id
WHERE p.product_id IS NULL;
-- Finding: 0. Every item has a product record. (stg_products keeps all
-- products, including those with no category, so none are lost here.)

-- A3. Items whose seller does not exist in sellers.
SELECT COUNT(*) AS items_without_seller
FROM stg_items i
LEFT JOIN sellers s ON s.seller_id = i.seller_id
WHERE s.seller_id IS NULL;
-- Finding: 0. Every item has a seller record.

-- A4. Orders whose customer does not exist in customers.
SELECT COUNT(*) AS orders_without_customer
FROM stg_orders o
LEFT JOIN customers c ON c.customer_id = o.customer_id
WHERE c.customer_id IS NULL;
-- Finding: 0. Every order has a customer record.

-- A5. Orders in stg_payments (one row per order) with no matching order.
-- Counts ORDERS, not payment rows, because stg_payments has one row per order.
SELECT COUNT(*) AS payment_orders_without_order
FROM stg_payments pay
LEFT JOIN stg_orders o ON o.order_id = pay.order_id
WHERE o.order_id IS NULL;
-- Finding: 0. Every payment belongs to an existing order.

-- ----------------------------------------------------------------------------
-- CONTROLS: the same anti-join pattern, pointed at a relationship where
-- unmatched rows DO exist. If these return 0, the pattern is broken and the
-- zeros above mean nothing.
-- ----------------------------------------------------------------------------

-- A6. Orders with no items. (Parent-to-child direction: zero is NOT expected.)
SELECT COUNT(*) AS orders_without_items
FROM stg_orders o
LEFT JOIN stg_items i ON i.order_id = o.order_id
WHERE i.order_id IS NULL;
-- Finding: 775. Most are canceled or unavailable orders. An INNER JOIN from
-- orders to items would silently drop them (this is why direction matters).

-- A7. Orders with no payment record.
SELECT COUNT(*) AS orders_without_payment
FROM stg_orders o
LEFT JOIN stg_payments pay ON pay.order_id = o.order_id
WHERE pay.order_id IS NULL;
-- Finding: 1. One order has no payment row. An INNER JOIN to stg_payments
-- would drop it, which matters for the reconciliation in Part C.

-- ----------------------------------------------------------------------------
-- SUMMARY: all seven checks in one table. Every row must say OK.
-- ----------------------------------------------------------------------------
SELECT check_name, actual_value, expected_value,
       IF(actual_value = expected_value, 'OK', 'FAIL') AS result
FROM (
    SELECT 'A1 items without order' AS check_name, COUNT(*) AS actual_value, 0 AS expected_value
    FROM stg_items i LEFT JOIN stg_orders o ON o.order_id = i.order_id
    WHERE o.order_id IS NULL

    UNION ALL
    SELECT 'A2 items without product', COUNT(*), 0
    FROM stg_items i LEFT JOIN stg_products p ON p.product_id = i.product_id
    WHERE p.product_id IS NULL

    UNION ALL
    SELECT 'A3 items without seller', COUNT(*), 0
    FROM stg_items i LEFT JOIN sellers s ON s.seller_id = i.seller_id
    WHERE s.seller_id IS NULL

    UNION ALL
    SELECT 'A4 orders without customer', COUNT(*), 0
    FROM stg_orders o LEFT JOIN customers c ON c.customer_id = o.customer_id
    WHERE c.customer_id IS NULL

    UNION ALL
    SELECT 'A5 payment orders without order', COUNT(*), 0
    FROM stg_payments pay LEFT JOIN stg_orders o ON o.order_id = pay.order_id
    WHERE o.order_id IS NULL

    UNION ALL
    SELECT 'A6 control: orders without items', COUNT(*), 775
    FROM stg_orders o LEFT JOIN stg_items i ON i.order_id = o.order_id
    WHERE i.order_id IS NULL

    UNION ALL
    SELECT 'A7 control: orders without payment', COUNT(*), 1
    FROM stg_orders o LEFT JOIN stg_payments pay ON pay.order_id = o.order_id
    WHERE pay.order_id IS NULL
) AS checks;

-- DECISION (for docs/decisions.md):
-- D6. Joins from items to orders, products and sellers, and from orders to
--     customers, are INNER JOINs: A1 to A4 found no orphans, so nothing is
--     lost, and the joined tables have unique keys, so no rows are multiplied.
--     Joins in the parent-to-child direction (orders to items or payments)
--     need care: A6 and A7 show orders with no items or no payment.

-- ============================================================================
-- PART B: INTEGRATED ITEM-LEVEL TABLE
--
-- Grain:  one row = one delivered item unit (same grain as stg_items,
--         limited to revenue orders).
-- Joins:  stg_items -> stg_orders -> stg_products, sellers, customers.
--         All INNER JOINs (decision D6). Each one is many-to-one onto a table
--         with a unique key, so the row count must NOT change at any step.
-- Not joined here: payments. They are at ORDER grain, and joining them to
--         items would repeat each item once per payment (fan-out). They are
--         reconciled separately, at order grain, in Part C.
-- ============================================================================

-- B1. JOIN AUDIT: row count and revenue after each join, in one table.
-- Each step must show the same numbers as the one before it.
WITH revenue_items AS (
    SELECT
        i.order_id, i.order_item_id, o.customer_id, o.order_month,
        i.product_id, i.seller_id, i.price, i.freight_value
    FROM stg_items i
    INNER JOIN stg_orders o ON o.order_id = i.order_id
    WHERE o.is_revenue_order = 1
),
plus_products AS (
    SELECT ri.order_id, ri.order_item_id, ri.customer_id, ri.seller_id,
           ri.price, p.category_english
    FROM revenue_items ri
    INNER JOIN stg_products p ON p.product_id = ri.product_id
),
plus_sellers AS (
    SELECT pp.order_id, pp.order_item_id, pp.customer_id,
           pp.price, s.seller_state
    FROM plus_products pp
    INNER JOIN sellers s ON s.seller_id = pp.seller_id
),
plus_customers AS (
    SELECT ps.order_id, ps.order_item_id, ps.price, c.customer_state
    FROM plus_sellers ps
    INNER JOIN customers c ON c.customer_id = ps.customer_id
)
SELECT '1 items + delivered orders' AS step, COUNT(*) AS row_count, ROUND(SUM(price), 2) AS total_revenue FROM revenue_items
UNION ALL SELECT '2 + products',  COUNT(*), ROUND(SUM(price), 2) FROM plus_products
UNION ALL SELECT '3 + sellers',   COUNT(*), ROUND(SUM(price), 2) FROM plus_sellers
UNION ALL SELECT '4 + customers', COUNT(*), ROUND(SUM(price), 2) FROM plus_customers;
-- Finding: 110,197 rows and 13,221,498.11 at every step. No join multiplied or
-- dropped rows. The 110,197 rows are the delivered share of the 112,650 items.

-- B2. THE INTEGRATED VIEW (saved so files 04 and 05 can read from it).
CREATE OR REPLACE VIEW int_revenue_items AS
WITH revenue_items AS (
    SELECT
        i.order_id, i.order_item_id, o.customer_id, o.order_month,
        i.product_id, i.seller_id, i.price, i.freight_value
    FROM stg_items i
    INNER JOIN stg_orders o ON o.order_id = i.order_id
    WHERE o.is_revenue_order = 1
),
item_enriched AS (
    SELECT
        ri.order_id,
        ri.order_item_id,
        ri.order_month,
        ri.product_id,
        p.category_english,
        ri.seller_id,
        s.seller_state,
        c.customer_state,
        ri.price,
        ri.freight_value
    FROM revenue_items ri
    INNER JOIN stg_products p ON p.product_id  = ri.product_id
    INNER JOIN sellers s      ON s.seller_id   = ri.seller_id
    INNER JOIN customers c    ON c.customer_id = ri.customer_id
)
SELECT * FROM item_enriched;

-- B3. VALIDATE THE VIEW against the raw tables (independent of the staging
-- views and the joins above). Every row must say OK.
SELECT check_name, actual_value, expected_value,
       IF(actual_value = expected_value, 'OK', 'FAIL') AS result
FROM (
    SELECT 'int_revenue_items rows' AS check_name,
           (SELECT COUNT(*) FROM int_revenue_items) AS actual_value,
           (SELECT COUNT(*) FROM order_items oi
            JOIN orders o ON o.order_id = oi.order_id
            WHERE o.order_status = 'delivered') AS expected_value

    UNION ALL
    SELECT 'int_revenue_items SUM(price)',
           (SELECT SUM(price) FROM int_revenue_items),
           (SELECT SUM(oi.price) FROM order_items oi
            JOIN orders o ON o.order_id = oi.order_id
            WHERE o.order_status = 'delivered')

    UNION ALL
    SELECT 'distinct sellers',
           (SELECT COUNT(DISTINCT seller_id) FROM int_revenue_items),
           (SELECT COUNT(DISTINCT oi.seller_id) FROM order_items oi
            JOIN orders o ON o.order_id = oi.order_id
            WHERE o.order_status = 'delivered')

    UNION ALL
    SELECT 'distinct categories',
           (SELECT COUNT(DISTINCT category_english) FROM int_revenue_items),
           (SELECT COUNT(DISTINCT COALESCE(ct.product_category_name_english,
                                           p.product_category_name, 'unknown'))
            FROM order_items oi
            JOIN orders o   ON o.order_id = oi.order_id
            JOIN products p ON p.product_id = oi.product_id
            LEFT JOIN category_translation ct
                   ON ct.product_category_name = p.product_category_name
            WHERE o.order_status = 'delivered')

    UNION ALL
    SELECT 'rows with a NULL category or state (must be 0)',
           (SELECT COUNT(*) FROM int_revenue_items
            WHERE category_english IS NULL OR seller_state IS NULL
               OR customer_state IS NULL),
           0
) AS checks;
-- Finding: all rows OK. The view matches the raw tables on rows (110,197),
-- revenue (13,221,498.11), sellers (2,970) and categories (74, which includes
-- 'unknown'). Of 3,095 sellers, 2,970 have delivered sales; Day 4 asks why.

-- DECISION (for docs/decisions.md):
-- D7. Payments are not joined into the item-level view. They sit at order
--     grain and would multiply item rows; they are reconciled at order grain
--     in Part C.

-- ============================================================================
-- PART C: RECONCILE ITEM REVENUE WITH PAYMENTS (order grain)
--
-- Revenue is defined as SUM(price) of delivered items (decision D1). Payments
-- are only a cross-check on it. The comparison is done per order, because
-- payments exist at order grain; joining them to items would fan out.
-- Expected relationship: price + freight = total paid, within a 0.01 tolerance.
-- Amounts are in the dataset's currency (Brazilian reais), shown without a symbol.
-- ============================================================================

-- C0. One row per delivered order, with its class. Saved as a view so that
-- C1 to C3 read the same logic. LEFT JOIN keeps the order that has no payment
-- (an INNER JOIN would drop it silently, see A7).
CREATE OR REPLACE VIEW rec_order_reconciliation AS
WITH per_order AS (
    SELECT
        order_id,
        SUM(price)                  AS item_total,
        SUM(freight_value)          AS freight_total,
        SUM(price + freight_value)  AS expected_total
    FROM int_revenue_items
    GROUP BY order_id
)
SELECT
    po.order_id,
    po.item_total,
    po.freight_total,
    po.expected_total,
    pay.total_paid,
    pay.total_paid - po.expected_total AS diff_amount,
    CASE
        WHEN pay.total_paid IS NULL                              THEN 'no_payment'
        WHEN ABS(pay.total_paid - po.expected_total) <= 0.01     THEN 'matched'
        WHEN pay.total_paid > po.expected_total                  THEN 'paid_more'
        ELSE                                                          'paid_less'
    END AS match_status
FROM per_order po
LEFT JOIN stg_payments pay ON pay.order_id = po.order_id;

-- C1. Reconciliation summary by class.
SELECT
    match_status,
    COUNT(*)                         AS order_count,
    ROUND(SUM(item_total), 2)        AS sum_item_price,
    ROUND(SUM(expected_total), 2)    AS sum_price_plus_freight,
    ROUND(SUM(total_paid), 2)        AS sum_total_paid,
    ROUND(SUM(diff_amount), 2)       AS net_difference
FROM rec_order_reconciliation
GROUP BY match_status
ORDER BY order_count DESC;
-- Finding: of 96,478 delivered orders, 96,178 (99.69% of the 96,477 paid orders)
-- match within 0.01; 299 do not (260 paid more, 39 paid less); 1 has no payment.
-- Bridge to revenue: 13,221,363.14 (item price on the 96,477 paid orders)
-- + 134.97 (the unpaid order) = 13,221,498.11, the delivered item revenue.
-- Paid more than items + freight: net +3,031.22. Paid less: net -199.08.

-- C2. What do the mismatching orders have in common? One row per ORDER (payment
-- flags are aggregated per order first), so there is no fan-out, and the
-- matched orders give the baseline to compare against.
WITH payment_flags AS (
    SELECT
        order_id,
        MAX(payment_type = 'credit_card' AND payment_installments > 1) AS has_cc_installments,
        MAX(payment_type = 'voucher')                                   AS has_voucher
    FROM order_payments
    GROUP BY order_id
)
SELECT
    r.match_status,
    COUNT(*)                                  AS orders,
    SUM(f.has_cc_installments)                AS orders_with_cc_installments,
    ROUND(100 * AVG(f.has_cc_installments), 1) AS pct_cc_installments,
    SUM(f.has_voucher)                        AS orders_with_voucher,
    ROUND(100 * AVG(f.has_voucher), 1)        AS pct_voucher
FROM rec_order_reconciliation r
JOIN payment_flags f ON f.order_id = r.order_id
GROUP BY r.match_status
ORDER BY FIELD(r.match_status, 'matched', 'paid_more', 'paid_less');
-- Finding: 94.2% of the 260 paid-more orders (245) include a credit-card payment
-- in installments, against 51.4% of matched orders. That association is strong
-- and consistent with installment fees or interest added at checkout, but the
-- data does not prove the cause. The 39 paid-less orders show no such pattern:
-- 51.3% have installments (the same as matched orders) and none include a
-- voucher. 22 of them differ by 1.00 or less; the other 17 by up to 51.62.
-- No common cause was found for paid-less orders.

-- C3. VALIDATION. Every row must say OK.
SELECT check_name, actual_value, expected_value,
       IF(actual_value = expected_value, 'OK', 'FAIL') AS result
FROM (
    SELECT 'classes add up to delivered orders' AS check_name,
           (SELECT COUNT(*) FROM rec_order_reconciliation) AS actual_value,
           (SELECT COUNT(*) FROM orders WHERE order_status = 'delivered') AS expected_value

    UNION ALL
    SELECT 'item totals bridge to delivered revenue',
           (SELECT SUM(item_total) FROM rec_order_reconciliation),
           (SELECT SUM(price) FROM int_revenue_items)

    UNION ALL
    SELECT 'delivered orders with no payment',
           (SELECT COUNT(*) FROM rec_order_reconciliation WHERE match_status = 'no_payment'),
           (SELECT COUNT(*) FROM orders o
            LEFT JOIN order_payments p ON p.order_id = o.order_id
            WHERE o.order_status = 'delivered' AND p.order_id IS NULL)
) AS checks;

-- DECISION (for docs/decisions.md):
-- D8. Revenue stays defined as item price (D1); payments are a cross-check only.
--     99.69% of paid delivered orders reconcile within 0.01. The 299 that do
--     not (0.31%) are left unchanged: most paid-more cases carry credit-card
--     installments, so the difference is probably financing, not missing sales,
--     but this is a hypothesis. The 1 delivered order with no payment (134.97)
--     stays in revenue, because it is a delivered item sale.

-- ============================================================================
-- END OF FILE 03. Next: sql/04_anti_and_nonequi_joins.sql
-- ============================================================================
