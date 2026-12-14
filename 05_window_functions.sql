-- ============================================================================
-- OLIST PROJECT: WINDOW FUNCTIONS (categories, sellers per category, trend)
-- File:       sql/05_window_functions.sql
-- Depends on: 03_integration.sql (the int_revenue_items view must exist)
-- Purpose:    (A) rank product categories, (B) rank sellers INSIDE each
--             category with PARTITION BY, (C) monthly trend with LAG, running
--             totals and a moving average, (D) window frames.
-- Reminder:   a window function runs AFTER GROUP BY, so aggregate in a CTE
--             first and apply the window on top. MySQL has no QUALIFY, so to
--             filter on a window result, wrap it in a CTE and filter outside.
-- ============================================================================

USE olist;

-- ============================================================================
-- PART A: CATEGORIES (ranking, share, cumulative share)
-- ============================================================================

-- A1. Top 10 categories by revenue, with share and cumulative share.
-- The cumulative column is a running SUM over the rows ordered by revenue.
WITH category_revenue AS (
    SELECT category_english, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY category_english
)
SELECT
    category_english,
    ROUND(revenue, 2)                                       AS revenue,
    RANK() OVER (ORDER BY revenue DESC)                     AS revenue_rank,
    ROUND(100 * revenue / SUM(revenue) OVER (), 2)          AS pct_of_total,
    ROUND(100 * SUM(revenue) OVER (
              ORDER BY revenue DESC
              ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
          / SUM(revenue) OVER (), 2)                        AS cumulative_pct
FROM category_revenue
ORDER BY revenue_rank
LIMIT 10;
-- Finding: health_beauty leads with 1,233,131.72 (9.33% of revenue), then
-- watches_gifts (8.82%) and bed_bath_table (7.74%). The top 5 categories hold
-- 39.83% and the top 10 hold 62.43%. No single category dominates.

-- A2. How many categories make up 80% of revenue?
WITH category_revenue AS (
    SELECT category_english, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY category_english
),
cumulative AS (
    SELECT
        category_english,
        ROW_NUMBER() OVER (ORDER BY revenue DESC) AS category_rank,
        100 * SUM(revenue) OVER (
                  ORDER BY revenue DESC
                  ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
            / SUM(revenue) OVER ()                  AS cumulative_pct
    FROM category_revenue
)
SELECT
    MIN(category_rank)                       AS categories_needed_for_80_pct,
    (SELECT COUNT(*) FROM category_revenue)  AS total_categories
FROM cumulative
WHERE cumulative_pct >= 80;
-- Finding: 18 of the 74 categories (about a quarter) make up 80% of revenue.
-- The 74 include 'unknown' (products with no category).


-- ============================================================================
-- PART B: SELLERS INSIDE EACH CATEGORY  (PARTITION BY)
-- PARTITION BY restarts the window for every category, so ranks run 1, 2, 3...
-- within each category instead of across the whole table.
-- Grain of seller_category: one row per seller per category.
-- ============================================================================

-- B1. Top 3 sellers in each of the 3 biggest categories.
WITH seller_category AS (
    SELECT category_english, seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY category_english, seller_id
),
ranked AS (
    SELECT
        category_english,
        seller_id,
        revenue,
        RANK() OVER (PARTITION BY category_english ORDER BY revenue DESC) AS rank_in_category,
        ROUND(100 * revenue / SUM(revenue) OVER (PARTITION BY category_english), 1)
            AS pct_of_category
    FROM seller_category
),
category_rank AS (
    SELECT category_english,
           RANK() OVER (ORDER BY SUM(revenue) DESC) AS category_rank
    FROM seller_category
    GROUP BY category_english
)
SELECT
    cr.category_rank,
    r.category_english,
    r.rank_in_category,
    LEFT(r.seller_id, 8)  AS seller,
    ROUND(r.revenue, 2)   AS revenue,
    r.pct_of_category
FROM ranked r
JOIN category_rank cr ON cr.category_english = r.category_english
WHERE cr.category_rank <= 3
  AND r.rank_in_category <= 3
ORDER BY cr.category_rank, r.rank_in_category;
-- Finding: leadership inside a category varies a lot. In health_beauty (the
-- largest category) revenue is spread out: the top 3 sellers hold 6.4%, 5.8%
-- and 5.3%. In watches_gifts one seller (4869f7a5) holds 17.0%, and the top 3
-- hold 46.9%. In bed_bath_table the top 2 sellers hold 15.8% and 14.8%, and
-- the third only 5.3%.

-- B2. Which of the top 10 categories depend most on one seller?
-- Share of the category's revenue held by its #1 seller.
WITH seller_category AS (
    SELECT category_english, seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY category_english, seller_id
),
ranked AS (
    SELECT
        category_english,
        seller_id,
        revenue,
        ROW_NUMBER() OVER (PARTITION BY category_english ORDER BY revenue DESC) AS rn,
        SUM(revenue) OVER (PARTITION BY category_english)                       AS category_revenue
    FROM seller_category
),
top_categories AS (
    SELECT category_english
    FROM seller_category
    GROUP BY category_english
    ORDER BY SUM(revenue) DESC
    LIMIT 10
)
SELECT
    r.category_english,
    ROUND(r.category_revenue, 2)                    AS category_revenue,
    LEFT(r.seller_id, 8)                            AS top_seller,
    ROUND(100 * r.revenue / r.category_revenue, 1)  AS top_seller_pct
FROM ranked r
JOIN top_categories t ON t.category_english = r.category_english
WHERE r.rn = 1
ORDER BY r.category_revenue DESC;
-- Finding: among the 10 biggest categories, dependence on one seller ranges from
-- 4.8% (housewares) to 21.9% (cool_stuff). Next highest: watches_gifts 17.0%,
-- toys 16.8%, bed_bath_table 15.8%, furniture_decor 15.6%. The biggest category
-- (health_beauty) is the least dependent on one seller, at 6.4%.

-- B3. RANK can return more than 3 rows per category when sellers tie.
-- Compare the number of rows kept by RANK <= 3 with ROW_NUMBER <= 3.
WITH seller_category AS (
    SELECT category_english, seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY category_english, seller_id
),
ranked AS (
    SELECT
        category_english,
        RANK()       OVER (PARTITION BY category_english ORDER BY revenue DESC) AS rnk,
        ROW_NUMBER() OVER (PARTITION BY category_english ORDER BY revenue DESC) AS rn
    FROM seller_category
)
SELECT
    SUM(rnk <= 3) AS rows_kept_by_rank,
    SUM(rn  <= 3) AS rows_kept_by_row_number,
    COUNT(DISTINCT category_english) AS categories
FROM ranked;
-- Finding: RANK <= 3 and ROW_NUMBER <= 3 both keep 217 rows, so ties did not
-- change any top-3 list. 217 is below 74 x 3 = 222 because 5 category slots
-- are empty: some categories have fewer than 3 sellers. RANK is still the safer
-- choice when tied sellers should share a position, but check this count.


-- ============================================================================
-- PART C: MONTHLY TREND  (LAG, running total, moving average)
-- Window of months: 2017-01 to 2018-08 only (decision D3). LAG looks at the
-- previous ROW, so the months must be consecutive; C1's check proves they are.
-- ============================================================================

-- C1. Revenue per month with growth, running total and 3-month moving average.
WITH monthly AS (
    SELECT
        order_month,
        SUM(price)               AS revenue,
        COUNT(DISTINCT order_id) AS orders
    FROM int_revenue_items
    WHERE order_month BETWEEN '2017-01' AND '2018-08'
    GROUP BY order_month
)
SELECT
    order_month,
    orders,
    ROUND(revenue, 2) AS revenue,
    ROUND(100 * (revenue - LAG(revenue) OVER w) / LAG(revenue) OVER w, 1)
        AS mom_growth_pct,
    ROUND(SUM(revenue) OVER (w ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), 2)
        AS running_total,
    CASE
        WHEN COUNT(*) OVER (w ROWS BETWEEN 2 PRECEDING AND CURRENT ROW) = 3
        THEN ROUND(AVG(revenue) OVER (w ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 2)
    END AS moving_avg_3m
FROM monthly
WINDOW w AS (ORDER BY order_month)
ORDER BY order_month;
-- Finding: monthly revenue grew from 111,798.36 (2017-01) to a peak of 987,765.37
-- in 2017-11 (+52.4% on October), then fell 26.5% in December. In 2018 it stays
-- between about 826,000 and 978,000, peaking in 2018-05 (977,544.69), then dips:
-- June -12.4%, August 838,576.64 (-3.4%). Growth is strong through 2017 and
-- flat to slightly down in 2018. The November 2017 spike coincides with Black
-- Friday in Brazil, a plausible explanation that this data cannot prove.
-- (The first month has no previous month, so its growth is NULL. The moving
-- average shows NULL until three months are available, instead of an average
-- over fewer months that would look comparable but is not.)

-- C2. Are the months really consecutive? (LAG depends on it.)
SELECT
    COUNT(*) AS months_present,
    PERIOD_DIFF(REPLACE(MAX(order_month), '-', ''),
                REPLACE(MIN(order_month), '-', '')) + 1 AS months_expected
FROM (
    SELECT DISTINCT order_month
    FROM int_revenue_items
    WHERE order_month BETWEEN '2017-01' AND '2018-08'
) m;
-- Finding: 20 months present and 20 expected, so no month is missing inside the
-- window and LAG always compares a month with the month before it. Outside the
-- window it would not: November 2016 has no orders at all (see 01_profiling).

-- C3. The three strongest months by revenue.
WITH monthly AS (
    SELECT order_month, SUM(price) AS revenue
    FROM int_revenue_items
    WHERE order_month BETWEEN '2017-01' AND '2018-08'
    GROUP BY order_month
)
SELECT order_month, ROUND(revenue, 2) AS revenue,
       RANK() OVER (ORDER BY revenue DESC) AS revenue_rank
FROM monthly
ORDER BY revenue_rank
LIMIT 3;
-- Finding: the strongest months are 2017-11 (987,765.37), 2018-05 (977,544.69)
-- and 2018-04 (973,534.09). The running total ends at 13,181,027.13, which is
-- 99.69% of delivered revenue; the other 40,470.98 falls in months outside the
-- 2017-01 to 2018-08 window.


-- ============================================================================
-- PART D: WINDOW FRAMES  (ROWS vs RANGE)
-- A frame says which rows around the current one the function can see.
-- With ORDER BY and no frame, MySQL uses RANGE UNBOUNDED PRECEDING, which
-- treats tied rows as one group ("peers"). ROWS counts physical rows.
-- Demonstration: the 8 sellers tied at revenue 29.90, ordered by revenue.
-- ============================================================================
WITH seller_revenue AS (
    SELECT seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id
),
running AS (
    SELECT
        seller_id,
        revenue,
        ROW_NUMBER() OVER (ORDER BY revenue, seller_id) AS row_num,
        SUM(revenue) OVER (ORDER BY revenue)            AS running_default_range,
        SUM(revenue) OVER (ORDER BY revenue, seller_id
                           ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS running_rows
    FROM seller_revenue
)
SELECT LEFT(seller_id, 8) AS seller, ROUND(revenue, 2) AS revenue, row_num,
       ROUND(running_default_range, 2) AS running_default_range,
       ROUND(running_rows, 2)          AS running_rows
FROM running
WHERE revenue = 29.90
ORDER BY row_num;
-- Finding: the 8 sellers tied at 29.90 are rows 84 to 91 (ordered by revenue,
-- then seller_id). With the default frame (RANGE), all 8 show the same running
-- total, 1,827.46, because tied rows are treated as one group. With
-- ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW the total grows by 29.90 per
-- row, from 1,618.16 to 1,827.46. Use ROWS when you want a row-by-row running
-- total, and always write the frame explicitly.


-- ============================================================================
-- VALIDATION: every row must say OK.
-- ============================================================================
SELECT check_name, actual_value, expected_value,
       IF(actual_value = expected_value, 'OK', 'FAIL') AS result
FROM (
    SELECT 'category revenue adds up to delivered revenue' AS check_name,
           (SELECT SUM(revenue) FROM (
                SELECT SUM(price) AS revenue FROM int_revenue_items GROUP BY category_english) c) AS actual_value,
           (SELECT SUM(price) FROM int_revenue_items) AS expected_value

    UNION ALL
    SELECT 'seller x category revenue adds up to delivered revenue',
           (SELECT SUM(revenue) FROM (
                SELECT SUM(price) AS revenue FROM int_revenue_items
                GROUP BY category_english, seller_id) sc),
           (SELECT SUM(price) FROM int_revenue_items)

    UNION ALL
    SELECT 'monthly revenue (2017-01 to 2018-08) adds up to source',
           (SELECT SUM(revenue) FROM (
                SELECT SUM(price) AS revenue FROM int_revenue_items
                WHERE order_month BETWEEN '2017-01' AND '2018-08' GROUP BY order_month) m),
           (SELECT SUM(oi.price) FROM order_items oi
            JOIN orders o ON o.order_id = oi.order_id
            WHERE o.order_status = 'delivered'
              AND DATE_FORMAT(o.order_purchase_timestamp, '%Y-%m') BETWEEN '2017-01' AND '2018-08')

    UNION ALL
    SELECT 'months in window = months expected',
           (SELECT COUNT(DISTINCT order_month) FROM int_revenue_items
            WHERE order_month BETWEEN '2017-01' AND '2018-08'),
           20

    UNION ALL
    SELECT 'last running total = window revenue',
           (SELECT MAX(rt) FROM (
                SELECT SUM(revenue) OVER (ORDER BY order_month
                       ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS rt
                FROM (SELECT order_month, SUM(price) AS revenue FROM int_revenue_items
                      WHERE order_month BETWEEN '2017-01' AND '2018-08'
                      GROUP BY order_month) m) r),
           (SELECT SUM(price) FROM int_revenue_items
            WHERE order_month BETWEEN '2017-01' AND '2018-08')
) AS checks;

-- DECISIONS (for docs/decisions.md):
-- D12. Month-based windows (LAG, running total, moving average) use only
--      2017-01 to 2018-08, so LAG always compares consecutive months.
-- D13. The moving average is shown only when a full 3-month window exists.
-- D14. Top-N per category uses ROW_NUMBER when exactly N rows are required,
--      and RANK when tied sellers should share a position (B3 shows the effect).

-- ============================================================================
-- END OF FILE 05. Next: sql/06_concentration_and_tiers.sql
-- ============================================================================
