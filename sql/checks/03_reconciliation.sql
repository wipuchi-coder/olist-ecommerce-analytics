CREATE TEMP VIEW reconciliation AS
WITH joined_items AS (
    SELECT f.order_id, f.order_item_id, f.price, f.freight_value,
           d.date_key IS NULL OR c.customer_id IS NULL OR p.product_id IS NULL OR s.seller_id IS NULL AS missing_dim
    FROM public.fact_order_items AS f
    LEFT JOIN public.dim_date AS d USING (date_key)
    LEFT JOIN public.dim_customer AS c USING (customer_id)
    LEFT JOIN public.dim_product AS p USING (product_id)
    LEFT JOIN public.dim_seller AS s USING (seller_id)
),
joined_orders AS (
    SELECT f.order_id, d.date_key IS NULL OR c.customer_id IS NULL AS missing_dim
    FROM public.fact_orders AS f
    LEFT JOIN public.dim_date AS d USING (date_key)
    LEFT JOIN public.dim_customer AS c USING (customer_id)
)
SELECT 'item rows after dimensions' AS metric, count(*)::numeric AS actual,
       (SELECT count(*) FROM public.stg_order_items)::numeric AS expected FROM joined_items
UNION ALL SELECT 'duplicate item keys', count(*) - count(DISTINCT (order_id, order_item_id)), 0 FROM joined_items
UNION ALL SELECT 'item dimension misses', count(*) FILTER (WHERE missing_dim), 0 FROM joined_items
UNION ALL SELECT 'item GMV', sum(price), (SELECT sum(price) FROM public.stg_order_items) FROM joined_items
UNION ALL SELECT 'item freight', sum(freight_value), (SELECT sum(freight_value) FROM public.stg_order_items) FROM joined_items
UNION ALL SELECT 'item value including freight', sum(price + freight_value), (SELECT sum(price + freight_value) FROM public.stg_order_items) FROM joined_items
UNION ALL SELECT 'order rows after dimensions', count(*), 60000 FROM joined_orders
UNION ALL SELECT 'duplicate order keys', count(*) - count(DISTINCT order_id), 0 FROM joined_orders
UNION ALL SELECT 'order dimension misses', count(*) FILTER (WHERE missing_dim), 0 FROM joined_orders
UNION ALL SELECT 'order GMV', sum(order_gmv), (SELECT sum(price) FROM public.stg_order_items) FROM public.fact_orders
UNION ALL SELECT 'order freight', sum(total_freight), (SELECT sum(freight_value) FROM public.stg_order_items) FROM public.fact_orders
UNION ALL SELECT 'payments', sum(total_paid), (SELECT sum(payment_value) FROM public.stg_order_payments) FROM public.fact_orders
UNION ALL SELECT 'reviews represented', count(review_score), (SELECT count(DISTINCT order_id) FROM public.stg_order_reviews) FROM public.fact_orders;
TABLE reconciliation;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM reconciliation WHERE actual IS DISTINCT FROM expected) THEN
        RAISE EXCEPTION 'Dimensional reconciliation failed';
    END IF;
END
$$;
