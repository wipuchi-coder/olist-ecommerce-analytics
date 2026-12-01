CREATE OR REPLACE VIEW public.dim_date AS
WITH limits AS (
    SELECT min((purchase_ts AT TIME ZONE 'America/Sao_Paulo')::date) AS first_date,
           max((purchase_ts AT TIME ZONE 'America/Sao_Paulo')::date) AS last_date
    FROM public.stg_orders
),
calendar AS (
    SELECT first_date + day_offset AS full_date
    FROM limits CROSS JOIN LATERAL generate_series(0, last_date - first_date) AS day_offset
)
SELECT to_char(full_date, 'YYYYMMDD')::int AS date_key, full_date,
       extract(year FROM full_date)::int AS year, extract(quarter FROM full_date)::int AS quarter,
       extract(month FROM full_date)::int AS month, to_char(full_date, 'FMMonth') AS month_name,
       extract(isodow FROM full_date)::int AS day_of_week,
       extract(isodow FROM full_date) IN (6,7) AS is_weekend
FROM calendar;

CREATE OR REPLACE VIEW public.dim_customer AS
SELECT customer_id, customer_unique_id, zip_code_prefix, city, state FROM public.stg_customers;

CREATE OR REPLACE VIEW public.dim_seller AS
SELECT seller_id, zip_code_prefix, city, state FROM public.stg_sellers;

CREATE OR REPLACE VIEW public.dim_product AS
WITH sizes AS (
    SELECT product_id, category_name, weight_g, length_cm::numeric * height_cm * width_cm AS volume_cm3
    FROM public.stg_products
)
SELECT product_id, category_name, weight_g, volume_cm3,
       CASE WHEN volume_cm3 IS NULL THEN 'unknown'
            WHEN volume_cm3 < 5000 THEN 'small'
            WHEN volume_cm3 < 30000 THEN 'medium'
            ELSE 'large' END AS size_tier
FROM sizes;

CREATE OR REPLACE VIEW public.fact_order_items AS
SELECT i.order_id, i.order_item_id, to_char(o.purchase_ts AT TIME ZONE 'America/Sao_Paulo', 'YYYYMMDD')::int AS date_key,
       o.customer_id, c.customer_unique_id, i.product_id, i.seller_id, o.order_status,
       o.purchase_ts, o.delivered_customer_ts, o.estimated_delivery_ts, i.price, i.freight_value,
       i.price + i.freight_value AS total_item_value, o.order_status = 'delivered' AS is_delivered,
       o.delivery_delay_days > 0 AS is_delayed, o.delivery_delay_days, o.delivery_days
FROM public.stg_order_items AS i
JOIN public.stg_orders AS o USING (order_id)
JOIN public.dim_customer AS c USING (customer_id);

CREATE OR REPLACE VIEW public.fact_orders AS
WITH items AS (
    SELECT order_id, count(*) AS items_count, sum(price) AS order_gmv, sum(freight_value) AS total_freight
    FROM public.stg_order_items GROUP BY order_id
),
payments AS (
    SELECT order_id, sum(payment_value) AS total_paid,
           (array_agg(payment_type ORDER BY payment_value DESC, payment_sequential))[1] AS primary_payment_type,
           max(payment_installments) AS max_installments
    FROM public.stg_order_payments GROUP BY order_id
),
reviews AS (
    SELECT DISTINCT ON (order_id) order_id, review_score
    FROM public.stg_order_reviews
    ORDER BY order_id, review_creation_ts DESC, review_id DESC
)
SELECT o.order_id, to_char(o.purchase_ts AT TIME ZONE 'America/Sao_Paulo', 'YYYYMMDD')::int AS date_key,
       o.customer_id, c.customer_unique_id, o.order_status, coalesce(i.items_count, 0) AS items_count,
       coalesce(i.order_gmv, 0.00) AS order_gmv, coalesce(i.total_freight, 0.00) AS total_freight,
       p.total_paid, p.primary_payment_type, p.max_installments, r.review_score,
       o.delivery_delay_days > 0 AS is_delayed, o.purchase_ts, o.delivery_delay_days
FROM public.stg_orders AS o
JOIN public.dim_customer AS c USING (customer_id)
LEFT JOIN items AS i USING (order_id)
LEFT JOIN payments AS p USING (order_id)
LEFT JOIN reviews AS r USING (order_id);

COMMENT ON VIEW public.fact_order_items IS 'One row per order and item position. Freight is tracked separately from merchandise GMV.';
COMMENT ON VIEW public.fact_orders IS 'One row per order. Child facts are reduced to order grain before joining.';
COMMENT ON COLUMN public.fact_orders.primary_payment_type IS 'Largest payment by value; earliest sequence breaks ties.';
COMMENT ON COLUMN public.fact_orders.review_score IS 'Latest review score by review creation instant and review identifier.';
COMMENT ON COLUMN public.fact_orders.is_delayed IS 'Unknown if there is no usable delivered timestamp.';
