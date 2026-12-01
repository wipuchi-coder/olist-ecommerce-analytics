CREATE TEMP VIEW mock_checks AS
SELECT 'customers' AS metric, count(*) AS actual, 45000 AS expected FROM public.stg_customers
UNION ALL SELECT 'buyer identities', count(DISTINCT customer_unique_id), 38000 FROM public.stg_customers
UNION ALL SELECT 'sellers', count(*), 800 FROM public.stg_sellers
UNION ALL SELECT 'products', count(*), 1500 FROM public.stg_products
UNION ALL SELECT 'orders', count(*), 60000 FROM public.stg_orders
UNION ALL SELECT 'items', count(*), 72000 FROM public.stg_order_items
UNION ALL SELECT 'payments', count(*), 65000 FROM public.stg_order_payments
UNION ALL SELECT 'reviews', count(*), 55000 FROM public.stg_order_reviews
UNION ALL SELECT 'canceled orders with delivery', count(*), 0 FROM public.stg_orders
    WHERE order_status = 'canceled' AND (delivered_customer_ts IS NOT NULL OR delivered_carrier_ts IS NOT NULL)
UNION ALL SELECT 'purchase years', count(DISTINCT EXTRACT(YEAR FROM purchase_ts AT TIME ZONE 'America/Sao_Paulo')), 3 FROM public.stg_orders;
TABLE mock_checks;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM mock_checks WHERE actual <> expected)
       OR NOT EXISTS (SELECT 1 FROM public.stg_orders WHERE delivery_delay_days > 0)
       OR NOT EXISTS (SELECT 1 FROM public.stg_products WHERE category_name = 'uncategorized')
       OR NOT EXISTS (SELECT 1 FROM public.stg_order_payments WHERE payment_sequential > 1)
       OR NOT EXISTS (SELECT 1 FROM public.stg_order_payments WHERE payment_installments > 1) THEN
        RAISE EXCEPTION 'Synthetic load gate failed';
    END IF;
END
$$;
