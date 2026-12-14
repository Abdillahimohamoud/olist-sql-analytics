-- =====================================================================
-- sql/00_create_and_load.sql  -  create the schema and load the 7 Olist tables
--
-- The data is NOT in this repository. Download it from Kaggle:
--   https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce
-- and extract these 7 files to C:/olist/ :
--   olist_customers_dataset.csv, olist_sellers_dataset.csv,
--   olist_products_dataset.csv, product_category_name_translation.csv,
--   olist_orders_dataset.csv, olist_order_items_dataset.csv,
--   olist_order_payments_dataset.csv
-- (the geolocation and reviews files are not used)
--
-- BEFORE RUNNING (MySQL 8):
--   1. Workbench: Edit connection > Advanced > "Others" box: OPT_LOCAL_INFILE=1
--      then reconnect.
--   2. As an admin user, run once:   SET GLOBAL local_infile = 1;
--   3. Run this whole script (Ctrl+Shift+Enter). If your files are elsewhere,
--      change the 7 paths in the LOAD DATA lines.
--
-- Safe to re-run: it drops and recreates the 7 tables.
-- Expected row counts are checked at the end; every row must say OK.
-- =====================================================================

CREATE DATABASE IF NOT EXISTS olist CHARACTER SET utf8mb4;
USE olist;

DROP TABLE IF EXISTS order_payments, order_items, orders, customers,
    sellers, products, category_translation;

-- ---------------------------------------------------------------------
-- 1. TABLES
-- ---------------------------------------------------------------------
CREATE TABLE customers (
    customer_id              VARCHAR(32) NOT NULL,
    customer_unique_id       VARCHAR(32) NOT NULL,
    customer_zip_code_prefix VARCHAR(5),
    customer_city            VARCHAR(60),
    customer_state           CHAR(2),
    PRIMARY KEY (customer_id)
);

CREATE TABLE sellers (
    seller_id              VARCHAR(32) NOT NULL,
    seller_zip_code_prefix VARCHAR(5),
    seller_city            VARCHAR(60),
    seller_state           CHAR(2),
    PRIMARY KEY (seller_id)
);

CREATE TABLE products (
    product_id                 VARCHAR(32) NOT NULL,
    product_category_name      VARCHAR(60),
    product_name_lenght        INT,   -- sic: the source file misspells "length"
    product_description_lenght INT,   -- sic
    product_photos_qty         INT,
    product_weight_g           INT,
    product_length_cm          INT,
    product_height_cm          INT,
    product_width_cm           INT,
    PRIMARY KEY (product_id)
);

CREATE TABLE category_translation (
    product_category_name         VARCHAR(60) NOT NULL,
    product_category_name_english VARCHAR(60),
    PRIMARY KEY (product_category_name)
);

CREATE TABLE orders (
    order_id                      VARCHAR(32) NOT NULL,
    customer_id                   VARCHAR(32) NOT NULL,
    order_status                  VARCHAR(20),
    order_purchase_timestamp      DATETIME,
    order_approved_at             DATETIME,
    order_delivered_carrier_date  DATETIME,
    order_delivered_customer_date DATETIME,
    order_estimated_delivery_date DATETIME,
    PRIMARY KEY (order_id)
);

CREATE TABLE order_items (
    order_id            VARCHAR(32) NOT NULL,
    order_item_id       INT NOT NULL,
    product_id          VARCHAR(32) NOT NULL,
    seller_id           VARCHAR(32) NOT NULL,
    shipping_limit_date DATETIME,
    price               DECIMAL(10,2),
    freight_value       DECIMAL(10,2),
    PRIMARY KEY (order_id, order_item_id)
);

CREATE TABLE order_payments (
    order_id             VARCHAR(32) NOT NULL,
    payment_sequential   INT NOT NULL,
    payment_type         VARCHAR(20),
    payment_installments INT,
    payment_value        DECIMAL(10,2),
    PRIMARY KEY (order_id, payment_sequential)
);

-- ---------------------------------------------------------------------
-- 2. LOAD THE CSV FILES
-- The last column of each file goes through TRIM(TRAILING '\r' ...) so
-- the script works whether the file has Unix (\n) or Windows (\r\n)
-- line endings. NULLIF turns empty cells into real NULLs.
-- ---------------------------------------------------------------------
LOAD DATA LOCAL INFILE 'C:/olist/olist_customers_dataset.csv'
INTO TABLE customers
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(customer_id, customer_unique_id, customer_zip_code_prefix, customer_city, @state)
SET customer_state = TRIM(TRAILING '\r' FROM @state);

LOAD DATA LOCAL INFILE 'C:/olist/olist_sellers_dataset.csv'
INTO TABLE sellers
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(seller_id, seller_zip_code_prefix, seller_city, @state)
SET seller_state = TRIM(TRAILING '\r' FROM @state);

LOAD DATA LOCAL INFILE 'C:/olist/olist_products_dataset.csv'
INTO TABLE products
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(product_id, @cat, @namelen, @desclen, @photos, @weight, @len, @height, @width)
SET product_category_name      = NULLIF(@cat, ''),
    product_name_lenght        = NULLIF(@namelen, ''),
    product_description_lenght = NULLIF(@desclen, ''),
    product_photos_qty         = NULLIF(@photos, ''),
    product_weight_g           = NULLIF(@weight, ''),
    product_length_cm          = NULLIF(@len, ''),
    product_height_cm          = NULLIF(@height, ''),
    product_width_cm           = NULLIF(TRIM(TRAILING '\r' FROM @width), '');

LOAD DATA LOCAL INFILE 'C:/olist/product_category_name_translation.csv'
INTO TABLE category_translation
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(product_category_name, @english)
SET product_category_name_english = TRIM(TRAILING '\r' FROM @english);

LOAD DATA LOCAL INFILE 'C:/olist/olist_orders_dataset.csv'
INTO TABLE orders
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(order_id, customer_id, order_status, order_purchase_timestamp,
 @approved, @carrier, @delivered, @estimated)
SET order_approved_at             = NULLIF(@approved, ''),
    order_delivered_carrier_date  = NULLIF(@carrier, ''),
    order_delivered_customer_date = NULLIF(@delivered, ''),
    order_estimated_delivery_date = TRIM(TRAILING '\r' FROM @estimated);

LOAD DATA LOCAL INFILE 'C:/olist/olist_order_items_dataset.csv'
INTO TABLE order_items
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(order_id, order_item_id, product_id, seller_id, shipping_limit_date, price, @freight)
SET freight_value = TRIM(TRAILING '\r' FROM @freight);

LOAD DATA LOCAL INFILE 'C:/olist/olist_order_payments_dataset.csv'
INTO TABLE order_payments
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(order_id, payment_sequential, payment_type, payment_installments, @pvalue)
SET payment_value = TRIM(TRAILING '\r' FROM @pvalue);

-- ---------------------------------------------------------------------
-- 3. CHECK: compare "loaded" with "expected". Every row must say OK.
-- ---------------------------------------------------------------------
SELECT t AS table_name, n AS loaded, expected,
       IF(n = expected, 'OK', 'FAIL - do not continue') AS result
FROM (
    SELECT 'customers' t, COUNT(*) n, 99441 expected FROM customers
    UNION ALL SELECT 'sellers',              COUNT(*),   3095 FROM sellers
    UNION ALL SELECT 'products',             COUNT(*),  32951 FROM products
    UNION ALL SELECT 'category_translation', COUNT(*),     71 FROM category_translation
    UNION ALL SELECT 'orders',               COUNT(*),  99441 FROM orders
    UNION ALL SELECT 'order_items',          COUNT(*), 112650 FROM order_items
    UNION ALL SELECT 'order_payments',       COUNT(*), 103886 FROM order_payments
) AS check_counts;
