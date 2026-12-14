# Olist E-commerce Revenue Analysis (advanced SQL, MySQL 8)

**Business question:** which sellers and product categories drive revenue, and how concentrated is that revenue?

This project answers it with advanced SQL only: multi-table and non-equi joins, chained CTEs, and window functions, on the public Olist Brazilian e-commerce dataset. Every step is validated against the source tables, and every rule that changes a number is recorded in [`docs/decisions.md`](docs/decisions.md).

## Key findings

Revenue here means the item price of **delivered** orders (freight excluded): **13,221,498.11** from 96,478 orders, 110,197 item units, 2,970 sellers and 74 product categories (including `unknown`).

1. **Revenue is highly concentrated in sellers.** 127 sellers (4.3%) earn half of all revenue. The top 10% of sellers earn 67.11% and the top 20% earn 82.29%.
2. **Categories are much less concentrated.** The largest, `health_beauty`, holds 9.33%. 18 of 74 categories make up 80%.
3. **Big categories depend on their strongest sellers.** Top-decile sellers earn 93.4% of `watches_gifts`, 83.7% of `bed_bath_table`, 73.9% of `computers_accessories`, 69.3% of `health_beauty` and 56.2% of `sports_leisure`.
4. **The biggest sellers are mostly specialists.** Eight of the top 10 earn at least 80% of their revenue in one category.
5. **Revenue grew through 2017, peaked in November 2017 and was flat in 2018.** Monthly revenue rose from 111,798.36 (2017-01) to 987,765.37 (2017-11), then stayed between about 826,000 and 978,000.

| Seller tier (quartiles by revenue) | Sellers | Share of revenue |
|---|---|---|
| Tier 1 (top) | 743 | 86.8% |
| Tier 2 | 743 | 9.9% |
| Tier 3 | 742 | 2.7% |
| Tier 4 | 742 | 0.6% |

## Data

- Source: [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) on Kaggle. About 100,000 real, anonymized orders from 2016-09 to 2018-10. Licence: **CC BY-NC-SA 4.0** (attribution, non-commercial, share-alike). Thanks to Olist for releasing it.
- The data is **not** included in this repository. Download it from Kaggle and use 7 of the 9 files (customers, sellers, products, category translation, orders, order items, order payments). The geolocation and reviews files are not needed for this question.
- Amounts are in Brazilian reais, as in the source.

## Repository structure

```
sql/
  00_create_and_load.sql          schema and data load, with row-count checks
  01_profiling.sql                data profiling (status, dates, prices, payments)
  02_staging.sql                  four staging views and their validation
  03_integration.sql              orphan checks, item-level view, payment reconciliation
  04_anti_and_nonequi_joins.sql   anti-joins, revenue bands (range join), first window functions
  05_window_functions.sql         categories, sellers per category, monthly trend, frames
  06_concentration_and_tiers.sql  cumulative share, NTILE tiers, final answers
docs/
  decisions.md                    every rule that changes a number, with reason and evidence
LICENSE                           MIT licence for the project code and documentation
.gitignore                        keeps the raw data out of the repository
```

## How to run

MySQL 8.0 or later is required (CTEs and window functions). Run the files in numeric order, because files 03 to 06 read views created by files 02 and 03. `00_create_and_load.sql` explains the settings needed for `LOAD DATA LOCAL INFILE`. Files `00` and `02` to `06` end with a validation table whose rows must all say `OK`.

## Method

The project is built in layers, each tested before the next one uses it.

1. **Profiling** (`01`): understand status mix, date range, prices, payments and missing values before building anything.
2. **Staging** (`02`): four views with a clearly stated grain. `stg_payments` is aggregated to one row per order so that payments cannot multiply item rows.
3. **Integration** (`03`): orphan anti-joins prove the `INNER JOIN`s are safe. The view `int_revenue_items` joins six tables at item grain, with a row-count and revenue audit after every join (110,197 rows and 13,221,498.11 at each step).
4. **Analysis** (`04` to `06`): anti-joins, a range join, and window functions.

### Skills demonstrated

| Skill | Where |
|---|---|
| Multi-table `INNER JOIN` with join audit | `03` |
| Anti-joins (`LEFT JOIN ... IS NULL`, `NOT EXISTS`, `NOT IN`) | `03`, `04` |
| Non-equi (range) join | `04` revenue bands, `06` cumulative-share targets |
| `CROSS JOIN` | `06` |
| Chained CTEs | every file |
| `RANK`, `DENSE_RANK`, `ROW_NUMBER` and tie behaviour | `04`, `05` |
| `PARTITION BY` | `05`, `06` |
| `LAG`, running total, moving average, window frames (`ROWS` vs `RANGE`) | `05` |
| `NTILE`, cumulative share | `06` |

## Validation

- **Fan-out test:** joining items directly to payments inflated item revenue from 13,591,643.70 to 14,209,115.34 without any error, which is why payments are aggregated before joining.
- **Reconciliation:** 99.69% of paid delivered orders match item price plus freight within 0.01 (96,178 of 96,477). 299 do not; among the 260 that were paid more, 94.2% include a credit-card payment in installments, against 51.4% of matched orders. This suggests financing fees but is not proven by the data.
- **Source-based checks:** each stage compares its totals with the raw tables, not with typed-in numbers.

## Limitations

- Revenue is item price of delivered orders. 370,145.59 (2.72% of all item revenue) sits in other order statuses and is excluded. 125 sellers have no delivered sale.
- Time analysis covers 2017-01 to 2018-08 only; other months are almost empty or missing.
- The November 2017 peak coincides with Black Friday in Brazil, but this data cannot prove that explanation.
- The cause of the payment mismatches is a hypothesis.
- Seller revenue bands are hand-chosen. `NTILE` can split tied sellers across a tier boundary.
- One marketplace over about two years; results describe this dataset, not e-commerce in general.

## How I used AI

I used Claude as a learning assistant and reviewer throughout this project. It helped me understand SQL concepts such as data grain, join fan-out, anti-joins, and window functions. It also reviewed my queries, identified potential errors, assisted with data-loading issues, and provided reference versions of some SQL scripts.

Specifically: I wrote the first versions of the profiling, staging, integration, and payment-reconciliation queries myself, and Claude reviewed them and corrected errors. The data loader (`00_create_and_load.sql`) and polished or reference versions of several scripts were provided by Claude, and I compared them with my own work.

I personally executed the queries, checked the results using validation queries, and reviewed the logic behind each analysis. I take responsibility for the final project and can explain the SQL techniques and decisions used.

## Credits and licence

- **Data:** Olist, via Kaggle, [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce), licensed under CC BY-NC-SA 4.0. The dataset is not redistributed in this repository.
- **Code and documentation:** the SQL scripts and documentation in this repository are released under the MIT License (see [`LICENSE`](LICENSE)). This licence covers only the project code and documentation, not the Olist dataset.
