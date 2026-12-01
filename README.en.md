> 🌐 **Language / Idioma:** [🇪🇸 Español](README.md) | [🇺🇸 English](README.en.md)

# E-Commerce Performance & Retention Analytics

A PostgreSQL 16 portfolio project inspired by the public [Brazilian E-Commerce by Olist dataset](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce). It answers marketplace questions about buyer retention, delivered merchandise value, payment profiles, seller performance, and shipping reliability. The reproducible demo uses synthetic data from seed 42. The data and findings do not represent Olist's actual operations.

## Pipeline and star schema

The Python loader streams rows through psycopg COPY in one transaction. Seven normalized source tables enforce primary and foreign keys, statuses, and numeric ranges. Staging normalizes geography and category names and computes elapsed delivery and delay days. The analytics layer exposes two facts at separate grains.

```mermaid
erDiagram
    dim_date ||..o{ fact_orders : "dates"
    dim_customer ||..o{ fact_orders : "places"
    dim_date ||..o{ fact_order_items : "dates"
    dim_customer ||..o{ fact_order_items : "buys"
    dim_seller ||..o{ fact_order_items : "fulfills"
    dim_product ||..o{ fact_order_items : "describes"

    dim_date {
        int date_key PK
        date full_date
    }
    dim_customer {
        varchar customer_id PK
        varchar customer_unique_id
        text state
    }
    dim_seller {
        varchar seller_id PK
        text state
    }
    dim_product {
        varchar product_id PK
        text category_name
        numeric volume_cm3
    }
    fact_orders {
        varchar order_id PK
        int date_key FK
        varchar customer_id FK
        numeric order_gmv
        numeric total_paid
    }
    fact_order_items {
        varchar order_id PK
        int order_item_id PK
        int date_key FK
        varchar customer_id FK
        varchar seller_id FK
        varchar product_id FK
        numeric price
        numeric freight_value
    }
```

Logical dimension keys are shown above. PostgreSQL enforces the physical keys in the [relational model](docs/erd.en.md). Use the order fact for retention, payments and reviews, and the item fact for product or seller metrics. `customer_id` identifies a source customer record; `customer_unique_id` identifies a buyer across those records. Board-level GMV excludes freight and uses delivered orders. Purchase dates and month boundaries use `America/Sao_Paulo`.

The order fact aggregates items and payments independently and keeps the latest review before joining. The primary payment method comes from the payment with the largest value; the lowest sequence breaks ties. Delivery durations and delays are NULL when the delivery timestamp is missing or invalid.

## Data quality and reconciliation

| Control | Verified result |
| --- | ---: |
| Customer records / buyer identities | 45,000 / 38,000 |
| Sellers / products | 800 / 1,500 |
| Orders / items | 60,000 / 72,000 |
| Payment sequences / reviews | 65,000 / 55,000 |
| Duplicate keys / missing dimensions after joins | 0 / 0 |
| Item merchandise value / freight | R$17,316,032.78 / R$1,825,000.16 |
| Gross item value and paid total | R$19,141,032.94 each |
| Delivered merchandise GMV, categories and months | R$16,104,430.00 each |

The [load checks](sql/checks/02_mock_counts.sql) and [dimensional reconciliation](sql/checks/03_reconciliation.sql) raise errors on a failed assertion. Reconciliation checks the item grain against all four dimensions and the order grain against its date and customer dimensions.

## Key business findings

| Query | Observed result |
| --- | --- |
| Q1 · Retention | 15 of 708 January 2024 buyers returned in month 1 (2.12%). |
| Q2 · Rating by delay | On-time orders averaged 4.41 stars, versus 3.48 for mild and 2.50 for severe delays. |
| Q3 · Category Pareto | 10 of 13 categories generated 81.09% of delivered GMV. |
| Q4 · Seller ranking | BA leader `s0365` earned R$26,756.84 over 87 delivered orders and was on time in 81.61%. |
| Q5 · Purchase frequency | 12,739 buyers qualified as repeat purchasers. Mean gaps were 188.60 days in quartile 1 and 626.76 in quartile 4. |
| Q6 · Payments | Credit card with 2–3 installments covered 18,789 orders with a R$318.19 average paid ticket. |
| Q7 · Shipping routes | SP → RJ averaged R$42.34 in freight and 11.25 days, versus R$23.42 and 7.60 days for SP → SP. |
| Q8 · Monthly growth | December 2026 delivered GMV was R$539,985.98 (+5.54% MoM), with a three-month mean of R$534,091.32. |

See [measured samples and definitions](docs/insights_summary.en.md) and the [eight business queries](sql/04_business_queries.sql).

## SQL performance tuning

The baseline survey selected Q7, Q4, and Q1 as the three most expensive of eight queries. The table shows median execution time from three warm measurements per phase on PostgreSQL 16.16, after one warm-up. The original access paths stayed the same after index creation.

| Query | Baseline | Original + indexes | Rewrite + indexes | Reduction |
| --- | --- | --- | --- | ---: |
| Q1 · Retention | 209.757 ms · Seq Scan | 219.661 ms · Seq Scan | 120.045 ms · Seq Scan | 42.77% |
| Q4 · Top sellers | 234.880 ms · Seq Scan | 213.352 ms · Seq Scan | 138.898 ms · orders Seq Scan, items Index Only Scan | 40.86% |
| Q7 · Shipping routes | 223.897 ms · Seq Scan | 228.302 ms · Seq Scan | 193.851 ms · Seq Scan | 13.42% |

Q1 deduplicates buyer-month activity before the cohort window. Q4 reduces items to seller/order grain before joining; the covering item index removes temporary I/O and serves the scan without heap fetches. Q7 removes a redundant customer join while retaining its external sort. Shared reads stayed at zero in all warm-cache phases. The [executable benchmark](sql/05_performance.sql) records buffers and verifies result equivalence with two-way `EXCEPT ALL`. Run it on the local demo; it recreates the four indexes it owns.

## Quickstart (3 commands)

Use Docker Compose v2 and Python 3 with venv and timezone data on macOS, Linux, or WSL. From the repository root, run against a fresh project volume:

```sh
docker compose up -d --wait
sh scripts/bootstrap.sh
docker compose exec -T db psql -X -U olist -d olist -v ON_ERROR_STOP=1 -f - < sql/04_business_queries.sql
```

The second command creates a virtual environment, installs psycopg, applies the schema, loads demo data, and creates staging and analytic views. Compose binds PostgreSQL to `127.0.0.1:5433` by default. If you change the port or password, export `POSTGRES_PORT` and `POSTGRES_PASSWORD` in the shell so both Compose and the loader see them. `docker compose down` stops the service and preserves the named volume.

To reproduce the demo controls and benchmark:

```sh
for file in sql/checks/02_mock_counts.sql sql/checks/03_reconciliation.sql sql/05_performance.sql; do
  docker compose exec -T db psql -X -U olist -d olist -v ON_ERROR_STOP=1 -f - < "$file" || break
done
```

### Import Olist CSV exports

Place all seven input files in `data/raw/`. The loader accepts names such as `olist_orders_dataset.csv` or `orders.csv` and recognizes official export headers as well as the target schema names. Apply `01_schema.sql` to a fresh database, install `requirements.txt`, run `python scripts/load_data.py --csv`, and apply `02_cleaning_views.sql` and `03_dimensional_model.sql`. Set `DATABASE_URL` for a different database.

The import interprets timestamps without an offset in São Paulo time. It maps source states `created` and `approved` to `processing`, omits undefined zero-value payment placeholders, maps zero installments to one for the target constraint, and retains the first input occurrence of duplicate review identifiers. Unexpected values or invalid keys fail the transaction. Counts and benchmark figures in this README are for the seeded demo.
