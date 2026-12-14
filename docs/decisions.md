# Decision log

Every rule that changes a number is written down here, with the reason and the evidence.
Amounts are in the dataset's currency (Brazilian reais), shown without a symbol.

| ID | Decision | Reason and evidence | File |
|---|---|---|---|
| D1 | Revenue means `SUM(price)` of order items. Freight is excluded. | Seller and category revenue should reflect what sellers sell. Freight is a shipping charge. | 02, 03 |
| D2 | Only orders with `order_status = 'delivered'` count as revenue. | Delivered orders carry 13,221,498.11 of 13,591,643.70 item revenue (97.28%). Canceled orders alone carry 95,235.27 and are not real sales. Shipped, invoiced and processing orders have no final outcome. Cost of the rule: 370,145.59 (2.72%) is excluded. | 01, 02 |
| D3 | Month-based analysis uses only 2017-01 to 2018-08. Seller and category totals use all delivered orders. | The first and last months are almost empty (for example 2016-12: 1 order, 2018-09: 16, 2018-10: 4) and November 2016 has no orders, so `LAG` would compare non-adjacent months. | 01, 05 |
| D4 | Payments are used only to cross-check revenue, never as the revenue figure. | Payments include freight and vouchers, and they exist at order grain, not item grain. | 03 |
| D5 | Products with no category become `unknown` (610). Products whose category has no translation keep the Portuguese name (13). | A `LEFT JOIN` with `COALESCE` keeps every product, so no revenue is lost. | 02 |
| D6 | Joins from items to orders, products and sellers, and from orders to customers, are `INNER JOIN`s. | Orphan anti-joins found 0 unmatched rows in each case, and the joined tables have unique keys, so nothing is lost or multiplied. | 03 |
| D7 | Payments are not joined into the item-level view. | Items are stored per unit and payments per payment. Joining them repeats each item once per payment and inflates revenue (13,591,643.70 became 14,209,115.34 in a test). | 03 |
| D8 | Item revenue vs payments is compared per order with a 0.01 tolerance. Mismatches are left unchanged. The 1 delivered order with no payment (134.97) stays in revenue. | 96,178 of 96,477 paid delivered orders (99.69%) match. Of the 299 that do not, 94.2% of the paid-more group include credit-card installments (51.4% of matched orders do), which suggests financing fees but is a hypothesis, not proven. | 03 |
| D9 | Seller rankings and bands include only the 2,970 sellers with delivered sales. The 125 without are reported separately. | Their items exist only in orders that were never delivered (processing, canceled, and so on). | 04 |
| D10 | Seller revenue bands: under 1,000 / 1,000 to 9,999.99 / 10,000 to 49,999.99 / 50,000 and above. Lower bound inclusive, upper bound exclusive. | Edges chosen by hand from the observed range. Validation proves no seller is lost or counted twice. | 04 |
| D11 | Leaderboards use `RANK` (tied sellers share a rank). `ROW_NUMBER` is used only where an exact row count matters. | Ties exist (461 sellers share a revenue value with another seller). | 04 |
| D12 | Month-based windows (`LAG`, running total, moving average) use only 2017-01 to 2018-08. | See D3. A check proves the 20 months are consecutive. | 05 |
| D13 | The 3-month moving average is shown only when three months exist. | A partial window looks comparable but is not. | 05 |
| D14 | Top-N per category uses `ROW_NUMBER` when exactly N rows are required and `RANK` when ties should share a position. | In this data both give 217 rows for the top 3 per category, so ties changed nothing. | 05 |
| D15 | Concentration cut-offs use `ROW_NUMBER` with a `seller_id` tiebreaker. | "Top 10%" then always contains the same 297 sellers, so results are repeatable. | 06 |
| D16 | Seller tiers use `NTILE` (equal counts); the Day 4 bands describe absolute size. Both are reported. | `NTILE` gives relative standing. Tied sellers can fall on either side of a tier boundary (219.80 appears in tiers 3 and 4). | 04, 06 |
| D17 | Files 04 to 06 cover delivered orders and the 2,970 sellers with sales. Exclusions are reported: 125 sellers and 370,145.59 in other statuses. | Keeps every result traceable to 13,221,498.11. | 04, 06 |
