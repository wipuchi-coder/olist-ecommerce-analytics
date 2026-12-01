CREATE OR REPLACE VIEW public.stg_customers AS
SELECT customer_id, customer_unique_id, TRIM(zip_code_prefix) AS zip_code_prefix,
       INITCAP(TRIM(city)) AS city, UPPER(TRIM(state)) AS state
FROM public.customers;

CREATE OR REPLACE VIEW public.stg_sellers AS
SELECT seller_id, TRIM(zip_code_prefix) AS zip_code_prefix,
       INITCAP(TRIM(city)) AS city, UPPER(TRIM(state)) AS state
FROM public.sellers;

CREATE OR REPLACE VIEW public.stg_products AS
SELECT product_id, COALESCE(NULLIF(TRIM(LOWER(category_name)), ''), 'uncategorized') AS category_name,
       weight_g, length_cm, height_cm, width_cm
FROM public.products;

CREATE OR REPLACE VIEW public.stg_orders AS
SELECT order_id, customer_id, order_status, purchase_ts, approved_ts, delivered_carrier_ts,
       delivered_customer_ts, estimated_delivery_ts,
       CASE WHEN order_status = 'delivered' AND delivered_customer_ts >= purchase_ts
            THEN EXTRACT(EPOCH FROM delivered_customer_ts - purchase_ts) / 86400.0 END AS delivery_days,
       CASE WHEN order_status = 'delivered' AND delivered_customer_ts >= purchase_ts
            THEN GREATEST(0, EXTRACT(EPOCH FROM delivered_customer_ts - estimated_delivery_ts) / 86400.0)
       END AS delivery_delay_days
FROM public.orders;

CREATE OR REPLACE VIEW public.stg_order_items AS
SELECT order_id, order_item_id, product_id, seller_id, shipping_limit_ts, price, freight_value
FROM public.order_items;

CREATE OR REPLACE VIEW public.stg_order_payments AS
SELECT order_id, payment_sequential, payment_type, payment_installments, payment_value
FROM public.order_payments;

CREATE OR REPLACE VIEW public.stg_order_reviews AS
SELECT review_id, order_id, review_score, review_creation_ts
FROM public.order_reviews;
