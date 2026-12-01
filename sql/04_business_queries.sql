-- Q1. Monthly retention cohorts
-- Business question: What share of buyers returns in each month after a first delivered purchase?
-- SQL techniques: window MIN, distinct monthly activity, calendar grid, conditional denominators.
-- Expected interpretation: month 0 is 100%; observed months without activity are zero.
-- The latest observation month is included and can be incomplete in imported data.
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

-- Q2. Delivery delays and review ratings
-- Business question: How do ratings vary with delay severity?
-- SQL techniques: CASE bucketing and FILTER aggregates at order grain.
-- Expected interpretation: any positive delay up to three elapsed days is mild.
-- Only delivered orders with measured delivery and a review enter the comparison.
WITH rated AS (
    SELECT review_score, CASE WHEN delivery_delay_days = 0 THEN 0
                              WHEN delivery_delay_days <= 3 THEN 1 ELSE 2 END AS severity
    FROM public.fact_orders
    WHERE order_status = 'delivered' AND delivery_delay_days IS NOT NULL AND review_score IS NOT NULL
)
SELECT CASE severity WHEN 0 THEN 'On time' WHEN 1 THEN 'Mild delay' ELSE 'Severe delay' END AS delivery_group,
       count(*) AS reviewed_orders, round(avg(review_score), 2) AS avg_rating,
       round(100.0 * count(*) FILTER (WHERE review_score = 1) / count(*), 2) AS one_star_pct
FROM rated GROUP BY severity ORDER BY severity;

-- Q3. Category Pareto
-- Business question: How many categories account for at least 80% of delivered merchandise GMV?
-- SQL techniques: category aggregation, cumulative SUM with ROWS, threshold and window counts.
-- Expected interpretation: include the category crossing 80%; exclude freight from GMV.
WITH revenue_by_category AS (
    SELECT p.category_name, sum(f.price) AS revenue
    FROM public.fact_order_items AS f JOIN public.dim_product AS p USING (product_id)
    WHERE f.is_delivered
    GROUP BY p.category_name
),
running AS (
    SELECT *, row_number() OVER revenue_order AS category_rank,
           sum(revenue) OVER (revenue_order ROWS UNBOUNDED PRECEDING) AS accumulated,
           sum(revenue) OVER () AS total_gmv
    FROM revenue_by_category
    WINDOW revenue_order AS (ORDER BY revenue DESC, category_name)
),
threshold AS (
    SELECT *, total_gmv > 0 AND accumulated - revenue < 0.80 * total_gmv AS in_top_80
    FROM running
)
SELECT category_rank, category_name, revenue, round(100.0 * accumulated / nullif(total_gmv, 0), 2) AS cumulative_pct,
       in_top_80, count(*) FILTER (WHERE in_top_80) OVER () AS categories_for_80,
       round(100.0 * count(*) FILTER (WHERE in_top_80) OVER () / count(*) OVER (), 2) AS category_share_pct
FROM threshold ORDER BY category_rank;

-- Q4. Top sellers by state
-- Business question: Which sellers lead each state by GMV and delivery reliability?
-- SQL techniques: seller/order preaggregation, conditional rate, HAVING and DENSE_RANK.
-- Expected interpretation: sellers need 20 distinct delivered orders. GMV ranks first;
-- on-time rate breaks ties and uses only deliveries with a measurable delay.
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

-- Q5. Time between repeat purchases
-- Business question: How long do repeat buyers wait between delivered purchases?
-- SQL techniques: LAG, EPOCH duration, per-buyer aggregation and NTILE(4).
-- Expected interpretation: buyers with at least two purchases qualify. Quartile 1
-- has the highest observed frequency, and each buyer carries equal weight in gap averages.
WITH sequence AS (
    SELECT customer_unique_id,
           extract(epoch FROM purchase_ts - lag(purchase_ts) OVER (
               PARTITION BY customer_unique_id ORDER BY purchase_ts, order_id)) / 86400.0 AS gap_days
    FROM public.fact_orders WHERE order_status = 'delivered'
),
per_buyer AS (
    SELECT customer_unique_id, count(*) AS purchases, avg(gap_days) AS avg_gap
    FROM sequence GROUP BY customer_unique_id HAVING count(*) >= 2
),
quartiles AS (
    SELECT *, ntile(4) OVER (ORDER BY purchases DESC, avg_gap, customer_unique_id) AS frequency_quartile
    FROM per_buyer
)
SELECT frequency_quartile, count(*) AS buyers, min(purchases) AS min_purchases, max(purchases) AS max_purchases,
       round(avg(purchases), 2) AS avg_purchases, round(avg(avg_gap), 2) AS avg_days_between
FROM quartiles GROUP BY frequency_quartile ORDER BY frequency_quartile;

-- Q6. Payment methods and installments
-- Business question: How do paid ticket, order volume and cancellation vary by payment profile?
-- SQL techniques: CASE, GROUP BY and FILTER at order grain.
-- Expected interpretation: the largest payment determines the method, the highest
-- installment count determines the band, and an unpaid order remains in the denominator.
WITH profiles AS (
    SELECT coalesce(primary_payment_type, 'no payment') AS method,
           CASE WHEN max_installments IS NULL THEN 0 WHEN max_installments = 1 THEN 1
                WHEN max_installments <= 3 THEN 2 WHEN max_installments <= 6 THEN 3 ELSE 4 END AS band,
           total_paid, order_status
    FROM public.fact_orders
)
SELECT method, CASE band WHEN 0 THEN 'unknown' WHEN 1 THEN '1' WHEN 2 THEN '2-3'
                         WHEN 3 THEN '4-6' ELSE '7+' END AS installment_band,
       count(*) AS orders, round(avg(total_paid), 2) AS avg_paid,
       round(100.0 * count(*) FILTER (WHERE order_status = 'canceled') / count(*), 2) AS cancellation_pct
FROM profiles GROUP BY method, band ORDER BY method, band;

-- Q7. Interstate shipping corridors
-- Business question: Which seller-to-customer state routes carry higher freight or delay?
-- SQL techniques: order/route preaggregation, joins to seller and customer dimensions, FILTER.
-- Expected interpretation: item freight is summed within a delivered order-route.
-- Each route contributes one observation per order; multi-state orders can appear in several routes.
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

-- Q8. Monthly GMV growth and rolling mean
-- Business question: How is delivered GMV changing relative to last month and the trailing quarter?
-- SQL techniques: complete calendar, LAG and a three-row rolling AVG.
-- Expected interpretation: a missing month has zero GMV. MoM is NULL without a
-- nonzero prior month. The first two rolling averages contain fewer than three months.
WITH months AS (
    SELECT DISTINCT date_trunc('month', full_date::timestamp)::date AS month FROM public.dim_date
),
monthly AS (
    SELECT date_trunc('month', purchase_ts AT TIME ZONE 'America/Sao_Paulo')::date AS month,
           sum(price) AS gmv
    FROM public.fact_order_items WHERE is_delivered GROUP BY 1
),
series AS (
    SELECT month, coalesce(gmv, 0.00) AS gmv FROM months LEFT JOIN monthly USING (month)
),
trend AS (
    SELECT *, lag(gmv) OVER (ORDER BY month) AS previous_gmv,
           avg(gmv) OVER (ORDER BY month ROWS BETWEEN 2 PRECEDING AND CURRENT ROW) AS rolling_avg
    FROM series
)
SELECT month, gmv, round(100.0 * (gmv - previous_gmv) / nullif(previous_gmv, 0), 2) AS mom_pct,
       round(rolling_avg, 2) AS rolling_three_month_gmv
FROM trend ORDER BY month;
