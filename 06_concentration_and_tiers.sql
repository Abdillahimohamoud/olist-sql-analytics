-- ============================================================================
-- OLIST PROJECT: CONCENTRATION, SELLER TIERS AND FINAL ANSWERS
-- File:       sql/06_concentration_and_tiers.sql
-- Depends on: 03_integration.sql (the int_revenue_items view must exist)
-- Business question: which sellers and product categories drive revenue, and
--                    how concentrated is that revenue?
-- Purpose:    (A) cumulative revenue share of sellers (Pareto), (B) seller
--             tiers with NTILE, (C) the final answer queries.
-- Scope:      only the 2,970 sellers with delivered sales (decision D9).
-- ============================================================================

USE olist;

-- ============================================================================
-- PART A: CUMULATIVE REVENUE SHARE OF SELLERS (Pareto)
-- Sellers are sorted from largest to smallest revenue. The running share says
-- how much of total revenue the first N sellers earn.
-- seller_id is a tiebreaker in ORDER BY so the order is repeatable.
-- ============================================================================

-- A1. How many sellers does it take to reach 50%, 80% and 90% of revenue?
-- The join of ranked sellers to the targets is a non-equi join (>=), as in
-- the revenue bands of file 04.
WITH seller_revenue AS (
    SELECT seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id
),
ranked AS (
    SELECT
        seller_id,
        revenue,
        ROW_NUMBER() OVER (ORDER BY revenue DESC, seller_id) AS seller_rank,
        COUNT(*) OVER ()                                      AS total_sellers,
        100 * SUM(revenue) OVER (
                  ORDER BY revenue DESC, seller_id
                  ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
            / SUM(revenue) OVER ()                            AS cumulative_pct
    FROM seller_revenue
),
targets AS (
    SELECT 50 AS target_pct
    UNION ALL SELECT 80
    UNION ALL SELECT 90
)
SELECT
    t.target_pct                                            AS revenue_share_target,
    MIN(r.seller_rank)                                      AS sellers_needed,
    ROUND(100 * MIN(r.seller_rank) / MAX(r.total_sellers), 1) AS pct_of_sellers
FROM targets t
JOIN ranked r ON r.cumulative_pct >= t.target_pct
GROUP BY t.target_pct
ORDER BY t.target_pct;
-- Finding: 127 sellers (4.3% of 2,970) earn 50% of revenue, 533 sellers (17.9%)
-- earn 80%, and 889 sellers (29.9%) earn 90%. Revenue is highly concentrated.

-- A2. Share of revenue earned by the top 1%, 5%, 10%, 20% and 50% of sellers.
-- CROSS JOIN pairs every ranked seller with every percentage; the CASE keeps
-- the sellers inside each cut-off.
WITH seller_revenue AS (
    SELECT seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id
),
ranked AS (
    SELECT
        revenue,
        ROW_NUMBER() OVER (ORDER BY revenue DESC, seller_id) AS seller_rank,
        COUNT(*) OVER ()                                      AS total_sellers
    FROM seller_revenue
),
cutoffs AS (
    SELECT 1 AS top_pct
    UNION ALL SELECT 5
    UNION ALL SELECT 10
    UNION ALL SELECT 20
    UNION ALL SELECT 50
)
SELECT
    c.top_pct,
    CEIL(c.top_pct / 100 * MAX(r.total_sellers))                   AS sellers_in_group,
    ROUND(100 * SUM(CASE WHEN r.seller_rank <= CEIL(c.top_pct / 100 * r.total_sellers)
                         THEN r.revenue END) / SUM(r.revenue), 2)   AS pct_of_revenue
FROM ranked r
CROSS JOIN cutoffs c
GROUP BY c.top_pct
ORDER BY c.top_pct;
-- Finding: the top 1% of sellers (30) earn 25.92% of revenue, the top 5% (149)
-- earn 53.06%, the top 10% (297) earn 67.11%, the top 20% (594) earn 82.29%
-- and the top 50% (1,485) earn 96.69%. This is close to the 80/20 pattern:
-- 20% of sellers earn about 82% of revenue.


-- ============================================================================
-- PART B: SELLER TIERS WITH NTILE
-- NTILE(n) splits the ordered rows into n groups of (almost) equal COUNT.
-- Day 4's bands used fixed money ranges (unequal counts). Tiers use equal
-- counts (unequal money ranges). Tier 1 = top sellers.
-- ============================================================================

-- B1. Quartiles: four tiers of sellers by revenue.
WITH seller_revenue AS (
    SELECT seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id
),
tiers AS (
    SELECT seller_id, revenue,
           NTILE(4) OVER (ORDER BY revenue DESC, seller_id) AS tier
    FROM seller_revenue
)
SELECT
    tier,
    COUNT(*)                                                       AS sellers,
    ROUND(MIN(revenue), 2)                                         AS min_revenue,
    ROUND(MAX(revenue), 2)                                         AS max_revenue,
    ROUND(SUM(revenue), 2)                                         AS tier_revenue,
    ROUND(100 * SUM(revenue) / SUM(SUM(revenue)) OVER (), 1)       AS pct_of_revenue
FROM tiers
GROUP BY tier
ORDER BY tier;
-- Finding: tier 1 (743 sellers, revenue from 3,501.74 up to 226,987.93) earns
-- 86.8% of revenue; tier 2 earns 9.9%; tier 3 earns 2.7%; tier 4 (742 sellers,
-- revenue from 6.50 up to 219.80) earns 0.6%. The value 219.80 appears in both
-- tier 3 (as its minimum) and tier 4 (as its maximum): tied sellers were split
-- across the tier boundary, which is the NTILE behaviour noted below.
-- NTILE note: 2,970 sellers do not divide evenly by 4, so the first two tiers
-- get 743 sellers and the last two get 742. NTILE never splits ties on purpose;
-- sellers with equal revenue can fall in different tiers (the tiebreaker
-- seller_id makes the split repeatable).

-- B2. Deciles: the top decile against the Day 4 result.
WITH seller_revenue AS (
    SELECT seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id
),
deciles AS (
    SELECT seller_id, revenue,
           NTILE(10) OVER (ORDER BY revenue DESC, seller_id) AS decile
    FROM seller_revenue
)
SELECT
    decile,
    COUNT(*)                                                  AS sellers,
    ROUND(SUM(revenue), 2)                                    AS decile_revenue,
    ROUND(100 * SUM(revenue) / SUM(SUM(revenue)) OVER (), 2)  AS pct_of_revenue,
    ROUND(100 * SUM(SUM(revenue)) OVER (
              ORDER BY decile ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
          / SUM(SUM(revenue)) OVER (), 2)                     AS cumulative_pct
FROM deciles
GROUP BY decile
ORDER BY decile;
-- Finding: the top decile (297 sellers) earns 8,873,076.37, or 67.11% of revenue,
-- exactly the figure from file 04 (C3), because 2,970 divides evenly by 10.
-- The top 3 deciles earn 90.05%. The bottom 5 deciles together earn 3.31%, and
-- the bottom decile only 0.10% (13,387.04).


-- ============================================================================
-- PART C: FINAL ANSWERS
-- ============================================================================

-- C1. Headline numbers (delivered orders, 2016-09 to 2018-10).
SELECT
    ROUND(SUM(price), 2)         AS delivered_item_revenue,
    COUNT(DISTINCT order_id)     AS delivered_orders,
    COUNT(*)                     AS item_units,
    COUNT(DISTINCT seller_id)    AS sellers_with_sales,
    COUNT(DISTINCT category_english) AS categories
FROM int_revenue_items;
-- Finding: 13,221,498.11 of item revenue from 96,478 delivered orders (110,197
-- item units), earned by 2,970 sellers across 74 categories (including
-- 'unknown'). Excluded: 370,145.59 in non-delivered orders (2.72% of all item
-- revenue) and 125 sellers with no delivered sale.

-- C2. The 10 biggest sellers and the category each one sells most in.
-- ROW_NUMBER() OVER (PARTITION BY seller_id ...) picks each seller's main
-- category; the other window functions give the seller's total and spread.
WITH seller_category AS (
    SELECT seller_id, category_english, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id, category_english
),
ranked AS (
    SELECT
        seller_id,
        category_english,
        revenue,
        ROW_NUMBER() OVER (PARTITION BY seller_id ORDER BY revenue DESC, category_english) AS rn,
        SUM(revenue) OVER (PARTITION BY seller_id)                                         AS seller_revenue,
        COUNT(*)     OVER (PARTITION BY seller_id)                                         AS categories_sold
    FROM seller_category
)
SELECT
    LEFT(seller_id, 8)                                 AS seller,
    ROUND(seller_revenue, 2)                           AS seller_revenue,
    category_english                                   AS main_category,
    ROUND(100 * revenue / seller_revenue, 1)           AS pct_in_main_category,
    categories_sold
FROM ranked
WHERE rn = 1
ORDER BY seller_revenue DESC
LIMIT 10;
-- Finding: the biggest seller earns 226,987.93 (1.72% of revenue). Eight of the
-- top 10 earn at least 80% of their revenue in one main category, so they are
-- specialists. The exception is the tenth (955fee92), which sells in 23
-- categories and earns only 29.1% in its main one. Three of the top 10 are in
-- watches_gifts, two in bed_bath_table and two in furniture_decor.

-- C3. How much of each big category's revenue comes from the top decile of
-- sellers? seller_decile has one row per seller, so joining it to the item
-- table is many-to-one and cannot multiply rows.
WITH seller_revenue AS (
    SELECT seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id
),
seller_decile AS (
    SELECT seller_id,
           NTILE(10) OVER (ORDER BY revenue DESC, seller_id) AS decile
    FROM seller_revenue
),
top_categories AS (
    SELECT category_english
    FROM int_revenue_items
    GROUP BY category_english
    ORDER BY SUM(price) DESC
    LIMIT 5
)
SELECT
    i.category_english,
    ROUND(SUM(i.price), 2)                                                      AS category_revenue,
    ROUND(100 * SUM(CASE WHEN d.decile = 1 THEN i.price END) / SUM(i.price), 1) AS pct_from_top_decile_sellers
FROM int_revenue_items i
JOIN seller_decile d     ON d.seller_id = i.seller_id
JOIN top_categories t    ON t.category_english = i.category_english
GROUP BY i.category_english
ORDER BY category_revenue DESC;
-- Finding: the top decile of sellers earns 93.4% of watches_gifts revenue, 83.7%
-- of bed_bath_table, 73.9% of computers_accessories, 69.3% of health_beauty and
-- 56.2% of sports_leisure, against 67.11% of revenue overall. Big categories
-- depend heavily on their strongest sellers; sports_leisure is the most
-- spread out of the five.


-- ============================================================================
-- VALIDATION: every row must say OK.
-- ============================================================================
WITH seller_revenue AS (
    SELECT seller_id, SUM(price) AS revenue
    FROM int_revenue_items
    GROUP BY seller_id
),
quartiles AS (
    SELECT seller_id, revenue, NTILE(4)  OVER (ORDER BY revenue DESC, seller_id) AS tier
    FROM seller_revenue
),
deciles AS (
    SELECT seller_id, revenue, NTILE(10) OVER (ORDER BY revenue DESC, seller_id) AS decile
    FROM seller_revenue
),
ranked AS (
    SELECT revenue,
           ROW_NUMBER() OVER (ORDER BY revenue DESC, seller_id) AS seller_rank,
           100 * SUM(revenue) OVER (ORDER BY revenue DESC, seller_id
                 ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
               / SUM(revenue) OVER () AS cumulative_pct
    FROM seller_revenue
)
SELECT check_name, actual_value, expected_value,
       IF(actual_value = expected_value, 'OK', 'FAIL') AS result
FROM (
    SELECT 'quartile sellers add up to all sellers' AS check_name,
           (SELECT COUNT(*) FROM quartiles) AS actual_value,
           (SELECT COUNT(*) FROM seller_revenue) AS expected_value

    UNION ALL
    SELECT 'quartile revenue adds up to delivered revenue',
           (SELECT SUM(revenue) FROM quartiles),
           (SELECT SUM(price) FROM int_revenue_items)

    UNION ALL
    SELECT 'decile revenue adds up to delivered revenue',
           (SELECT SUM(revenue) FROM deciles),
           (SELECT SUM(price) FROM int_revenue_items)

    UNION ALL
    SELECT 'cumulative share ends at 100%',
           (SELECT ROUND(MAX(cumulative_pct), 4) FROM ranked),
           100

    UNION ALL
    SELECT 'top decile revenue = top 10% of sellers (file 04, C3)',
           (SELECT ROUND(SUM(revenue), 2) FROM deciles WHERE decile = 1),
           (SELECT ROUND(SUM(revenue), 2) FROM (
                SELECT revenue,
                       ROW_NUMBER() OVER (ORDER BY revenue DESC, seller_id) AS rn,
                       COUNT(*) OVER () AS n
                FROM seller_revenue) r
            WHERE rn <= CEIL(0.10 * n))
) AS checks;

-- DECISIONS (for docs/decisions.md):
-- D15. Concentration is measured with ROW_NUMBER with a seller_id tiebreaker, so
--      cut-offs ("top 10%") always contain the same number of sellers.
-- D16. Seller tiers use NTILE (equal counts) for relative standing; the Day 4
--      bands (fixed money ranges) describe absolute size. Both are reported.
-- D17. Everything in files 04 to 06 covers only delivered orders and the 2,970
--      sellers with sales; the 125 sellers without delivered sales and the
--      370,145.59 in other order statuses are reported as exclusions.

-- ============================================================================
-- END OF FILE 06. Next: README.md, docs/decisions.md and the GitHub push.
-- ============================================================================
