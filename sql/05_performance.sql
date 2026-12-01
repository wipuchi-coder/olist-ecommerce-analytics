\set ON_ERROR_STOP on
-- PostgreSQL 16.16, 60,000 orders / 72,000 items, demo seed 42.
-- Initial survey medians (ms): Q7 235.513, Q4 226.683, Q1 218.089,
-- Q6 139.274, Q8 135.931, Q5 130.323, Q2 107.738, Q3 74.050.
-- Selected the three slowest from that survey. Repeated measurements can reorder them.
-- Each phase runs one warm-up (plan discarded) and three measured executions.
-- Sample medians below are accompanied by the root-node buffers from that sample.
-- Buffers: shared hit/read, then temporary read/write, in 8 KiB blocks.
-- All samples used warm shared buffers. Zero shared reads is not cold-cache evidence.
--
-- Q1 retention          ms      shared H/R  temp R/W  key scans
--   baseline           209.757   2092/0      0/0      sequential
--   indexes only       219.661   2092/0      0/0      sequential
--   rewrite + indexes  120.045   1717/0      0/0      sequential
-- The baseline joins customers again for the observation cutoff and sorts 55,809
-- delivered rows for window and distinct aggregates. Read the cutoff from orders,
-- deduplicate buyer-months before the cohort window, then count unique rows.
-- A high delivered share still favors sequential scans. Improvement: 42.77%.
--
-- Q4 seller ranking     ms      shared H/R  temp R/W  key scans
--   baseline           234.880   1725/0      541/542  sequential
--   indexes only       213.352   1725/0      541/542  sequential
--   rewrite + indexes  138.898   1114/0        0/0    orders Seq; items Index Only
-- The baseline orders 66,940 joined items before aggregation, spilling to disk.
-- Aggregate the items first at seller/order grain. The covering item index
-- supplies ordering and prices with zero heap fetches. Improvement: 40.86%.
--
-- Q7 shipping routes    ms      shared H/R  temp R/W  key scans
--   baseline           223.897   2100/0      541/542  sequential
--   indexes only       228.302   2100/0      541/542  sequential
--   rewrite + indexes  193.851   1725/0      541/542  sequential
-- The item fact already joins a customer record. The original route query
-- joins it a second time. Join each staging entity once and keep the identical
-- order/state-pair grain; the external route sort remains. Improvement: 13.42%.
--
-- The original plans kept the same access paths after index creation; timing
-- variation alone does not establish an index benefit. Only Q4 selected a new
-- index after rewriting. The orders/customer indexes are workload candidates
-- with storage and write costs, not proven wins on these three queries.
-- Both directions of EXCEPT ALL returned zero differing rows for Q1, Q4 and Q7.

-- Local demo only. VACUUM sets visibility for index-only scans in both phases.
VACUUM (ANALYZE);
BEGIN;
-- Reset just the indexes owned by this benchmark for repeatable comparisons.
DROP INDEX IF EXISTS public.olist_perf_orders_customer_purchase;
DROP INDEX IF EXISTS public.olist_perf_customer_identity;
DROP INDEX IF EXISTS public.olist_perf_delivered_cover;
DROP INDEX IF EXISTS public.olist_perf_item_order_seller_cover;

-- BASELINE
CREATE TEMP VIEW benchmark_q1 AS
WITH purchases AS (
    SELECT customer_unique_id,
           date_trunc('month', purchase_ts AT TIME ZONE 'America/Sao_Paulo')::date AS purchase_month,
           min(date_trunc('month', purchase_ts AT TIME ZONE 'America/Sao_Paulo'))
               OVER (PARTITION BY customer_unique_id)::date AS cohort_month
    FROM public.fact_orders
    WHERE order_status = 'delivered'
),
activity AS (
    SELECT cohort_month, purchase_month, count(DISTINCT customer_unique_id) AS active_buyers
    FROM purchases
    GROUP BY cohort_month, purchase_month
),
cohorts AS (
    SELECT cohort_month, active_buyers AS cohort_buyers FROM activity WHERE purchase_month = cohort_month
),
cutoff AS (
    SELECT date_trunc('month', max(purchase_ts) AT TIME ZONE 'America/Sao_Paulo') AS last_month
    FROM public.fact_orders
)
SELECT c.cohort_month, m.month_start::date AS activity_month,
       (extract(year FROM m.month_start) - extract(year FROM c.cohort_month))::int * 12
          + (extract(month FROM m.month_start) - extract(month FROM c.cohort_month))::int AS month_number,
       c.cohort_buyers, coalesce(a.active_buyers, 0) AS active_buyers,
       round(100.0 * coalesce(a.active_buyers, 0) / c.cohort_buyers, 2) AS retention_pct
FROM cohorts AS c CROSS JOIN cutoff AS t
CROSS JOIN LATERAL generate_series(c.cohort_month::timestamp, t.last_month, interval '1 month') AS m(month_start)
LEFT JOIN activity AS a ON a.cohort_month = c.cohort_month AND a.purchase_month = m.month_start::date
ORDER BY c.cohort_month, m.month_start;

CREATE TEMP VIEW benchmark_q4 AS
WITH seller_orders AS (
    SELECT seller_id, order_id, sum(price) AS gmv, max(delivery_delay_days) AS delay_days
    FROM public.fact_order_items WHERE is_delivered
    GROUP BY seller_id, order_id
),
metrics AS (
    SELECT s.state, x.seller_id, count(*) AS delivered_orders, sum(x.gmv) AS gmv,
           100.0 * count(*) FILTER (WHERE x.delay_days = 0) / nullif(count(x.delay_days), 0) AS on_time_pct
    FROM seller_orders AS x JOIN public.dim_seller AS s USING (seller_id)
    GROUP BY s.state, x.seller_id HAVING count(*) >= 20
),
ranks AS (
    SELECT *, dense_rank() OVER (PARTITION BY state ORDER BY gmv DESC, on_time_pct DESC NULLS LAST) AS state_rank
    FROM metrics
)
SELECT state, state_rank, seller_id, delivered_orders, gmv, round(on_time_pct, 2) AS on_time_pct
FROM ranks WHERE state_rank <= 3 ORDER BY state, state_rank, seller_id;

CREATE TEMP VIEW benchmark_q7 AS
WITH routes AS (
    SELECT f.order_id, s.state AS seller_state, c.state AS customer_state,
           sum(f.freight_value) AS freight, max(f.delivery_days) AS delivery_days,
           max(f.delivery_delay_days) AS delay_days
    FROM public.fact_order_items AS f
    JOIN public.dim_seller AS s USING (seller_id)
    JOIN public.dim_customer AS c USING (customer_id)
    WHERE f.is_delivered
    GROUP BY f.order_id, s.state, c.state
)
SELECT seller_state, customer_state, CASE WHEN seller_state = customer_state THEN 'Local' ELSE 'Interstate' END AS route_type,
       count(*) AS order_routes, round(avg(freight), 2) AS avg_freight,
       round(avg(delivery_days), 2) AS avg_delivery_days,
       round(100.0 * count(*) FILTER (WHERE delay_days > 0) / nullif(count(delay_days), 0), 2) AS delayed_pct
FROM routes GROUP BY seller_state, customer_state ORDER BY order_routes DESC, seller_state, customer_state;

\o /dev/null
\echo baseline Q1 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q1;
\o
\echo baseline Q1 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q1;
\echo baseline Q1 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q1;
\echo baseline Q1 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q1;
\o /dev/null
\echo baseline Q4 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q4;
\o
\echo baseline Q4 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q4;
\echo baseline Q4 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q4;
\echo baseline Q4 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q4;
\o /dev/null
\echo baseline Q7 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q7;
\o
\echo baseline Q7 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q7;
\echo baseline Q7 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q7;
\echo baseline Q7 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q7;

-- INDEXED
CREATE INDEX olist_perf_orders_customer_purchase ON public.orders (customer_id, purchase_ts);
CREATE INDEX olist_perf_customer_identity ON public.customers (customer_unique_id);
CREATE INDEX olist_perf_delivered_cover ON public.orders (customer_id, purchase_ts)
    INCLUDE (order_id, delivered_customer_ts, estimated_delivery_ts)
    WHERE order_status = 'delivered';
CREATE INDEX olist_perf_item_order_seller_cover ON public.order_items (order_id, seller_id) INCLUDE (price, freight_value);
ANALYZE;
\o /dev/null
\echo indexed Q1 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q1;
\o
\echo indexed Q1 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q1;
\echo indexed Q1 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q1;
\echo indexed Q1 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q1;
\o /dev/null
\echo indexed Q4 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q4;
\o
\echo indexed Q4 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q4;
\echo indexed Q4 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q4;
\echo indexed Q4 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q4;
\o /dev/null
\echo indexed Q7 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q7;
\o
\echo indexed Q7 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q7;
\echo indexed Q7 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q7;
\echo indexed Q7 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q7;

-- OPTIMIZED
CREATE TEMP VIEW optimized_q1 AS
WITH buyer_months AS (
    SELECT DISTINCT c.customer_unique_id,
           date_trunc('month', o.purchase_ts AT TIME ZONE 'America/Sao_Paulo')::date AS purchase_month
    FROM public.stg_orders AS o JOIN public.stg_customers AS c USING (customer_id)
    WHERE o.order_status = 'delivered'
),
purchases AS (
    SELECT *, min(purchase_month) OVER (PARTITION BY customer_unique_id) AS cohort_month
    FROM buyer_months
),
activity AS (
    SELECT cohort_month, purchase_month, count(*) AS active_buyers
    FROM purchases GROUP BY cohort_month, purchase_month
),
cohorts AS (
    SELECT cohort_month, active_buyers AS cohort_buyers FROM activity WHERE purchase_month = cohort_month
),
cutoff AS (
    SELECT date_trunc('month', max(purchase_ts) AT TIME ZONE 'America/Sao_Paulo') AS last_month
    FROM public.stg_orders
)
SELECT c.cohort_month, m.month_start::date AS activity_month,
       (extract(year FROM m.month_start) - extract(year FROM c.cohort_month))::int * 12
          + (extract(month FROM m.month_start) - extract(month FROM c.cohort_month))::int AS month_number,
       c.cohort_buyers, coalesce(a.active_buyers, 0) AS active_buyers,
       round(100.0 * coalesce(a.active_buyers, 0) / c.cohort_buyers, 2) AS retention_pct
FROM cohorts AS c CROSS JOIN cutoff AS t
CROSS JOIN LATERAL generate_series(c.cohort_month::timestamp, t.last_month, interval '1 month') AS m(month_start)
LEFT JOIN activity AS a ON a.cohort_month = c.cohort_month AND a.purchase_month = m.month_start::date
ORDER BY c.cohort_month, m.month_start;

CREATE TEMP VIEW optimized_q4 AS
WITH seller_orders AS (
    SELECT order_id, seller_id, sum(price) AS gmv
    FROM public.stg_order_items GROUP BY order_id, seller_id
),
metrics AS (
    SELECT s.state, x.seller_id, count(*) AS delivered_orders, sum(x.gmv) AS gmv,
           100.0 * count(*) FILTER (WHERE o.delivery_delay_days = 0)
                 / nullif(count(o.delivery_delay_days), 0) AS on_time_pct
    FROM seller_orders AS x
    JOIN public.stg_orders AS o USING (order_id)
    JOIN public.dim_seller AS s USING (seller_id)
    WHERE o.order_status = 'delivered'
    GROUP BY s.state, x.seller_id HAVING count(*) >= 20
),
ranks AS (
    SELECT *, dense_rank() OVER (PARTITION BY state ORDER BY gmv DESC, on_time_pct DESC NULLS LAST) AS state_rank
    FROM metrics
)
SELECT state, state_rank, seller_id, delivered_orders, gmv, round(on_time_pct, 2) AS on_time_pct
FROM ranks WHERE state_rank <= 3 ORDER BY state, state_rank, seller_id;

CREATE TEMP VIEW optimized_q7 AS
WITH routes AS (
    SELECT i.order_id, s.state AS seller_state, c.state AS customer_state,
           sum(i.freight_value) AS freight, max(o.delivery_days) AS delivery_days,
           max(o.delivery_delay_days) AS delay_days
    FROM public.stg_order_items AS i
    JOIN public.stg_orders AS o USING (order_id)
    JOIN public.stg_sellers AS s USING (seller_id)
    JOIN public.stg_customers AS c USING (customer_id)
    WHERE o.order_status = 'delivered'
    GROUP BY i.order_id, s.state, c.state
)
SELECT seller_state, customer_state, CASE WHEN seller_state = customer_state THEN 'Local' ELSE 'Interstate' END AS route_type,
       count(*) AS order_routes, round(avg(freight), 2) AS avg_freight,
       round(avg(delivery_days), 2) AS avg_delivery_days,
       round(100.0 * count(*) FILTER (WHERE delay_days > 0) / nullif(count(delay_days), 0), 2) AS delayed_pct
FROM routes GROUP BY seller_state, customer_state ORDER BY order_routes DESC, seller_state, customer_state;

\o /dev/null
\echo optimized Q1 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q1;
\o
\echo optimized Q1 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q1;
\echo optimized Q1 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q1;
\echo optimized Q1 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q1;
\o /dev/null
\echo optimized Q4 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q4;
\o
\echo optimized Q4 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q4;
\echo optimized Q4 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q4;
\echo optimized Q4 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q4;
\o /dev/null
\echo optimized Q7 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q7;
\o
\echo optimized Q7 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q7;
\echo optimized Q7 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q7;
\echo optimized Q7 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q7;

-- Both directions are required because a rewrite could add or drop rows.
SELECT 'Q1' AS query, count(*) AS differing_rows FROM (
    (SELECT * FROM benchmark_q1 EXCEPT ALL SELECT * FROM optimized_q1)
    UNION ALL
    (SELECT * FROM optimized_q1 EXCEPT ALL SELECT * FROM benchmark_q1)
) AS differences;
SELECT 'Q4' AS query, count(*) AS differing_rows FROM (
    (SELECT * FROM benchmark_q4 EXCEPT ALL SELECT * FROM optimized_q4)
    UNION ALL
    (SELECT * FROM optimized_q4 EXCEPT ALL SELECT * FROM benchmark_q4)
) AS differences;
SELECT 'Q7' AS query, count(*) AS differing_rows FROM (
    (SELECT * FROM benchmark_q7 EXCEPT ALL SELECT * FROM optimized_q7)
    UNION ALL
    (SELECT * FROM optimized_q7 EXCEPT ALL SELECT * FROM benchmark_q7)
) AS differences;
COMMIT;
