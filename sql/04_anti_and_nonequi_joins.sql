-- ============================================================================
-- OLIST PROJECT: ANTI-JOINS, NON-EQUI JOIN, FIRST WINDOW FUNCTIONS
-- File:       sql/04_anti_and_nonequi_joins.sql
-- Depends on: 03_integration.sql (the int_revenue_items view must exist)
-- Purpose:    (A) find parents with no sales, (B) group sellers into revenue
--             bands with a range join, (C) rank sellers with window functions.
-- ============================================================================

USE olist;

-- ============================================================================
-- PART A: ANTI-JOINS, PARENT TO CHILD
-- "Which sellers and products have no delivered sales?"
--
-- Performance note: int_revenue_items is a view built from joins and CTEs.
-- Joining a table directly to it (sellers LEFT JOIN int_revenue_items) took
-- over 40 seconds on my test copy, while the versions below took under a
-- second. The likely cause is that the view is materialized without an index,
-- so every seller is compared with all 110,197 rows. Aggregating to one row
-- per seller first keeps the join small. I did not inspect the query plan.
-- ============================================================================

-- A1. Sellers with no delivered sales.
WITH seller_sales AS (
    SELECT seller_id
    FROM int_revenue_items
    GROUP BY seller_id
)
SELECT COUNT(*) AS sellers_without_delivered_sales
FROM sellers s
LEFT JOIN seller_sales ss ON ss.seller_id = s.seller_id
WHERE ss.seller_id IS NULL;
-- Finding: 125 of the 3,095 sellers have no delivered sale. That explains the
-- gap between 3,095 sellers and the 2,970 seen in int_revenue_items.

-- A2. The same anti-join written three ways. All must agree.
WITH seller_sales AS (
    SELECT seller_id FROM int_revenue_items GROUP BY seller_id
)
SELECT 'LEFT JOIN ... IS NULL' AS method, COUNT(*) AS sellers_without_sales
FROM sellers s
LEFT JOIN seller_sales ss ON ss.seller_id = s.seller_id
WHERE ss.seller_id IS NULL
UNION ALL
SELECT 'NOT EXISTS', COUNT(*)
FROM sellers s
WHERE NOT EXISTS (SELECT 1 FROM seller_sales ss WHERE ss.seller_id = s.seller_id)
UNION ALL
SELECT 'NOT IN', COUNT(*)
FROM sellers s
WHERE s.seller_id NOT IN (SELECT seller_id FROM seller_sales);
-- Finding: all three return 125. NOT IN is the risky one: if the subquery ever
-- returned a single NULL, NOT IN would return nothing, with no error. Here
-- seller_id is never NULL, so it is safe, but LEFT JOIN or NOT EXISTS is the
-- better habit.

-- A3. Why do those 125 sellers have no delivered sales? Look at their items.
WITH seller_sales AS (
    SELECT seller_id FROM int_revenue_items GROUP BY seller_id
),
no_sales AS (
    SELECT s.seller_id
    FROM sellers s
    LEFT JOIN seller_sales ss ON ss.seller_id = s.seller_id
    WHERE ss.seller_id IS NULL
)
SELECT
    o.order_status,
    COUNT(DISTINCT i.seller_id) AS sellers,
    COUNT(*)                    AS items
FROM no_sales n
JOIN order_items i ON i.seller_id = n.seller_id
JOIN orders o      ON o.order_id  = i.order_id
GROUP BY o.order_status
ORDER BY sellers DESC;
-- Finding: every one of the 125 has items, but only in orders that were never
-- delivered: processing (67 sellers), canceled (51), invoiced (9), shipped (7),
-- unavailable (4), approved (1). A seller can appear in several statuses, so
-- the rows add up to more than 125. In total they have 206 items, and 76 of the
-- sellers have just one. No seller in the table has zero items.

-- A4. Products with no delivered sale.
WITH product_sales AS (
    SELECT product_id FROM int_revenue_items GROUP BY product_id
)
SELECT COUNT(*) AS products_without_delivered_sales
FROM stg_products p
LEFT JOIN product_sales ps ON ps.product_id = p.product_id
WHERE ps.product_id IS NULL;
-- Finding: 735 of 32,951 products have no delivered sale. Every product appears
-- in at least one item, so none was never ordered at all.


-- ============================================================================
-- PART B: NON-EQUI JOIN (range join): seller revenue bands
--
-- An equi-join matches with =. A non-equi join matches with a range: here a
-- seller joins the band whose lower bound <= revenue < upper bound.
-- Band rules, to avoid errors:
--   * lower bound inclusive (>=), upper bound exclusive (<), so a value on an
--     edge falls in exactly one band;
--   * no gaps and no overlaps, or sellers vanish or are counted twice;
--   * the last band has a very large upper bound instead of NULL.
-- Sellers without delivered sales are not in int_revenue_items, so they are
-- not banded (decision D9).
-- ============================================================================

-- B1. Sellers per band, with share of revenue.
WITH seller_revenue AS (
    SELECT seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id
),
bands AS (
    SELECT 'A: under 1,000'         AS band, 0     AS lower_bound, 1000       AS upper_bound
    UNION ALL
    SELECT 'B: 1,000 to 9,999.99',           1000,                10000
    UNION ALL
    SELECT 'C: 10,000 to 49,999.99',         10000,               50000
    UNION ALL
    SELECT 'D: 50,000 and above',            50000,               1000000000
)
SELECT
    b.band,
    COUNT(*)                                                      AS sellers,
    ROUND(SUM(sr.revenue), 2)                                     AS band_revenue,
    ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)              AS pct_of_sellers,
    ROUND(100 * SUM(sr.revenue) / SUM(SUM(sr.revenue)) OVER (), 1) AS pct_of_revenue
FROM seller_revenue sr
JOIN bands b
    ON sr.revenue >= b.lower_bound
   AND sr.revenue <  b.upper_bound
GROUP BY b.band
ORDER BY b.band;
-- Finding: 1,579 sellers (53.2%) earn under 1,000 and together 4.0% of revenue.
-- 38 sellers (1.3%) earn 50,000 or more and together 29.1%. The middle bands:
-- 1,109 sellers (30.0% of revenue) and 244 sellers (36.9%). Revenue is
-- concentrated in a small share of sellers. The band edges (1,000 / 10,000 /
-- 50,000) were chosen by hand after seeing the range (6.50 to 226,987.93).


-- ============================================================================
-- PART C: FIRST WINDOW FUNCTIONS
-- A window function computes over a set of rows without collapsing them, as
-- GROUP BY would. It runs AFTER GROUP BY, which is why seller revenue is
-- aggregated in a CTE first and the window function is applied on top of it.
-- ============================================================================

-- C1. Top 10 sellers by revenue, with rank and share of total revenue.
WITH seller_revenue AS (
    SELECT seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id
)
SELECT
    seller_id,
    ROUND(revenue, 2)                                  AS revenue,
    RANK() OVER (ORDER BY revenue DESC)                AS revenue_rank,
    ROUND(100 * revenue / SUM(revenue) OVER (), 2)     AS pct_of_total_revenue
FROM seller_revenue
ORDER BY revenue_rank
LIMIT 10;
-- Finding: the largest seller earns 226,987.93 (1.72% of revenue); the tenth
-- earns 131,836.71 (1.00%). No single seller dominates.

-- C2. ROW_NUMBER vs RANK vs DENSE_RANK on tied revenue.
-- 461 sellers share a revenue value with at least one other seller. Look at one
-- tie group (revenue 29.90, shared by 8 sellers) and the ranks it receives.
WITH seller_revenue AS (
    SELECT seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id
),
ranked AS (
    SELECT
        seller_id,
        revenue,
        ROW_NUMBER() OVER (ORDER BY revenue DESC) AS row_num,
        RANK()       OVER (ORDER BY revenue DESC) AS rnk,
        DENSE_RANK() OVER (ORDER BY revenue DESC) AS dense_rnk
    FROM seller_revenue
)
SELECT LEFT(seller_id, 8) AS seller, ROUND(revenue, 2) AS revenue, row_num, rnk, dense_rnk
FROM ranked
WHERE revenue = 29.90
ORDER BY row_num;
-- Finding: the 8 sellers tied at 29.90 get 8 different ROW_NUMBER values
-- (2880 to 2887; their order among themselves is arbitrary), the same RANK
-- (2880) and the same DENSE_RANK (2619). By definition, the next seller after
-- the tie gets RANK 2888 (a gap) but DENSE_RANK 2620 (no gap). Use ROW_NUMBER
-- when every row needs a unique number (add a tiebreaker for repeatable
-- results), RANK when ties should share a position, DENSE_RANK when positions
-- should have no gaps.

-- C3. Revenue concentration: share earned by the top 10 sellers and by the top
-- 10% of sellers. ROW_NUMBER is used so ties cannot change how many sellers
-- are counted.
WITH seller_revenue AS (
    SELECT seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id
),
ranked AS (
    SELECT
        revenue,
        ROW_NUMBER() OVER (ORDER BY revenue DESC) AS row_num,
        COUNT(*) OVER ()                          AS total_sellers
    FROM seller_revenue
)
SELECT
    ROUND(100 * SUM(CASE WHEN row_num <= 10 THEN revenue END) / SUM(revenue), 2)
        AS pct_revenue_top_10_sellers,
    ROUND(100 * SUM(CASE WHEN row_num <= CEIL(0.10 * total_sellers) THEN revenue END)
        / SUM(revenue), 2) AS pct_revenue_top_10_percent_of_sellers,
    MAX(total_sellers) AS total_sellers
FROM ranked;
-- Finding: the top 10 sellers earn 13.27% of revenue; the top 10% of sellers
-- (297 of 2,970) earn 67.11%. Day 5 turns this into a cumulative-share curve.


-- ============================================================================
-- VALIDATION: every row must say OK.
-- ============================================================================
WITH seller_revenue AS (
    SELECT seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id
),
bands AS (
    SELECT 0 AS lower_bound, 1000 AS upper_bound
    UNION ALL SELECT 1000, 10000
    UNION ALL SELECT 10000, 50000
    UNION ALL SELECT 50000, 1000000000
),
banded AS (
    SELECT sr.seller_id, sr.revenue
    FROM seller_revenue sr
    JOIN bands b ON sr.revenue >= b.lower_bound AND sr.revenue < b.upper_bound
),
seller_sales AS (
    SELECT seller_id FROM seller_revenue
),
no_sales AS (
    SELECT s.seller_id
    FROM sellers s
    LEFT JOIN seller_sales ss ON ss.seller_id = s.seller_id
    WHERE ss.seller_id IS NULL
)
SELECT check_name, actual_value, expected_value,
       IF(actual_value = expected_value, 'OK', 'FAIL') AS result
FROM (
    SELECT 'sellers with sales + without = all sellers' AS check_name,
           (SELECT COUNT(*) FROM seller_sales) + (SELECT COUNT(*) FROM no_sales) AS actual_value,
           (SELECT COUNT(*) FROM sellers)                                         AS expected_value

    UNION ALL
    SELECT 'every seller lands in exactly one band',
           (SELECT COUNT(*) FROM banded),
           (SELECT COUNT(*) FROM seller_revenue)

    UNION ALL
    SELECT 'band revenue adds up to delivered revenue',
           (SELECT SUM(revenue) FROM banded),
           (SELECT SUM(price) FROM int_revenue_items)

    UNION ALL
    SELECT 'sellers without sales (NOT EXISTS) = anti-join result',
           (SELECT COUNT(*) FROM sellers s
            WHERE NOT EXISTS (SELECT 1 FROM seller_sales ss WHERE ss.seller_id = s.seller_id)),
           (SELECT COUNT(*) FROM no_sales)

    UNION ALL
    SELECT 'sellers with no items at all (must be 0)',
           (SELECT COUNT(*) FROM sellers s
            WHERE NOT EXISTS (SELECT 1 FROM order_items i WHERE i.seller_id = s.seller_id)),
           0
) AS checks;

-- DECISIONS (for docs/decisions.md):
-- D9.  Seller rankings and bands include only the 2,970 sellers with delivered
--      sales. The 125 without are reported separately, not shown as zero-revenue
--      sellers, because their orders were never delivered.
-- D10. Revenue bands: under 1,000 / 1,000 to 9,999.99 / 10,000 to 49,999.99 /
--      50,000 and above. Lower bound inclusive, upper bound exclusive. Edges
--      were chosen by hand from the observed range; no seller sits exactly on
--      an edge, and the validation proves no seller is lost or counted twice.
-- D11. Seller leaderboards use RANK (tied sellers share a rank). ROW_NUMBER is
--      used only where an exact count of rows matters (top 10% in C3).

-- ============================================================================
-- END OF FILE 04. Next: sql/05_window_functions.sql
-- ============================================================================
