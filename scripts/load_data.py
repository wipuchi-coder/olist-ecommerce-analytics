"""Load the Olist demo with PostgreSQL COPY. Synthetic data is the default."""
import argparse
import csv
import os
from datetime import datetime, timedelta
from decimal import Decimal
from pathlib import Path
from random import Random
from zoneinfo import ZoneInfo

import psycopg
from psycopg import sql

RAW = Path(__file__).resolve().parents[1] / "data" / "raw"
TZ = ZoneInfo("America/Sao_Paulo")
# Target names and public Olist aliases, in dependency order.
FIELDS = {
    "customers": "customer_id customer_unique_id zip_code_prefix:customer_zip_code_prefix city:customer_city state:customer_state",
    "sellers": "seller_id zip_code_prefix:seller_zip_code_prefix city:seller_city state:seller_state",
    "products": "product_id category_name:product_category_name weight_g:product_weight_g length_cm:product_length_cm height_cm:product_height_cm width_cm:product_width_cm",
    "orders": "order_id customer_id order_status purchase_ts:order_purchase_timestamp approved_ts:order_approved_at delivered_carrier_ts:order_delivered_carrier_date delivered_customer_ts:order_delivered_customer_date estimated_delivery_ts:order_estimated_delivery_date",
    "order_items": "order_id order_item_id product_id seller_id shipping_limit_ts:shipping_limit_date price freight_value",
    "order_payments": "order_id payment_sequential payment_type payment_installments payment_value",
    "order_reviews": "review_id order_id review_score review_creation_ts:review_creation_date",
}
NULLABLE = set("category_name weight_g length_cm height_cm width_cm approved_ts delivered_carrier_ts delivered_customer_ts".split())
LOCATIONS = [
    ("são paulo", "SP", "01001"), ("rio de janeiro", "RJ", "20010"),
    ("belo horizonte", "MG", "30110"), ("porto alegre", "RS", "90010"),
    ("curitiba", "PR", "80010"), ("florianópolis", "SC", "88010"),
    ("salvador", "BA", "40010"),
]
CATEGORIES = ["beleza_saude", "cama_mesa_banho", "esporte_lazer", "informatica_acessorios",
              "moveis_decoracao", "utilidades_domesticas", "telefonia", "brinquedos",
              "relogios_presentes", "ferramentas_jardim", "papelaria", "livros"]
METHODS = ("credit_card", "boleto", "voucher", "debit_card")


def money(cents):
    return Decimal(cents).scaleb(-2)


def location(rng):
    return rng.choices(LOCATIONS, weights=(42, 15, 13, 8, 9, 6, 7))[0]


def mock(seed):
    rng = Random(seed)
    customers, sellers, products = [], [], []
    orders, items, payments, reviews = [], [], [], []
    seller_ids_by_state = {state: [] for _, state, _ in LOCATIONS}
    for i in range(45_000):
        city, state, postal = location(rng)
        identity = i if i < 38_000 else rng.randrange(7_000)
        customers.append((f"c{i:05}", f"u{identity:05}", postal, f" {city} ", state))
    for i in range(800):
        city, state, postal = LOCATIONS[i] if i < len(LOCATIONS) else location(rng)
        seller_id = f"s{i:04}"
        sellers.append((seller_id, postal, city, state))
        seller_ids_by_state[state].append(seller_id)
    product_prices = {}
    for i in range(1_500):
        product_id = f"p{i:04}"
        category = rng.choice(CATEGORIES)
        raw_category = rng.choices((category, f" {category.upper()} ", None, " "), (85, 10, 4, 1))[0]
        products.append((product_id, raw_category, rng.randrange(50, 12_000),
                         rng.randrange(10, 85), rng.randrange(3, 55), rng.randrange(8, 55)))
        product_prices[product_id] = rng.randrange(1_990, 45_001)
    all_sellers = [row[0] for row in sellers]
    seller_states = {row[0]: row[3] for row in sellers}
    product_ids = list(product_prices)
    customer_sequence = list(range(45_000)) + rng.choices(range(45_000), k=15_000)
    multi_items = set(rng.sample(range(60_000), 12_000))
    split_payment = set(rng.sample(range(60_000), 5_000))
    review_orders = set(rng.sample(range(60_000), 55_000))
    start = datetime(2024, 1, 1, tzinfo=TZ)
    for i, customer_index in enumerate(customer_sequence):
        customer_id, _, _, _, customer_state = customers[customer_index]
        order_id = f"o{i:05}"
        purchase = start + timedelta(days=int(1096 * rng.random() ** 0.83), seconds=rng.randrange(86400))
        seller_id = rng.choice(seller_ids_by_state[customer_state] if rng.random() < 0.52 else all_sellers)
        interstate = seller_states[seller_id] != customer_state
        estimate = purchase + timedelta(days=rng.randint(7, 10) + 3 * interstate)
        status = rng.choices(("delivered", "shipped", "canceled", "invoiced", "processing", "unavailable"),
                             (93, 2, 3, 0.8, 0.8, 0.4))[0]
        approved = None if status in ("canceled", "unavailable") else purchase + timedelta(minutes=rng.randint(10, 240))
        carrier = purchase + timedelta(days=2) if status in ("delivered", "shipped") else None
        late_days = rng.choices((-4, -2, 0, 1, 2, 3, 5, 8), (27, 30, 20, 5, 5, 4, 5, 4))[0]
        if interstate:
            late_days += rng.choices((0, 2), (78, 22))[0]
        delivered = estimate + timedelta(days=late_days) if status == "delivered" else None
        orders.append((order_id, customer_id, status, purchase, approved, carrier, delivered, estimate))
        paid_cents = 0
        for pos in range(1, 3 if i in multi_items else 2):
            product_id = rng.choice(product_ids)
            price = product_prices[product_id]
            freight = rng.randrange(1_050, 2_850) + (rng.randrange(800, 2_400) if interstate else 0)
            items.append((order_id, pos, product_id, seller_id, purchase + timedelta(days=4), money(price), money(freight)))
            paid_cents += price + freight
        method = rng.choices(METHODS, (72, 17, 5, 6))[0]
        installments = rng.choices((1, 2, 3, 6, 10), (35, 20, 23, 17, 5))[0] if method == "credit_card" else 1
        voucher = paid_cents // 5 if i in split_payment else 0
        payments.append((order_id, 1, method, installments, money(paid_cents - voucher)))
        if voucher:
            payments.append((order_id, 2, "voucher", 1, money(voucher)))
        if i in review_orders:
            weights = (2, 3, 8, 26, 61)
            if status != "delivered" or late_days > 3:
                weights = (31, 23, 19, 16, 11)
            elif late_days > 0:
                weights = (10, 12, 24, 31, 23)
            score = rng.choices((1, 2, 3, 4, 5), weights)[0]
            reviews.append((f"r{i:05}", order_id, score, (delivered or estimate) + timedelta(days=1)))
    return dict(zip(FIELDS, (customers, sellers, products, orders, items, payments, reviews)))


def field_mapping(table):
    return [tuple((pair.split(":", 1) + [pair])[:2]) for pair in FIELDS[table].split()]


def csv_rows(path, table):
    with path.open(encoding="utf-8-sig", newline="") as source:
        reader = csv.DictReader(source, strict=True)
        headers = set(reader.fieldnames or ())
        mapping = [(target, target if target in headers else alias) for target, alias in field_mapping(table)]
        missing = {alias for _, alias in mapping} - headers
        if missing:
            raise ValueError(f"{path.name}: missing columns {', '.join(sorted(missing))}")
        seen_reviews = set()
        for row in reader:
            if None in row or any(row[alias] is None for _, alias in mapping):
                raise ValueError(f"{path.name}:{reader.line_num}: malformed row")
            values = {name: row[alias] for name, alias in mapping}
            if table == "orders":
                status = values["order_status"].strip().lower()
                values["order_status"] = {"created": "processing", "approved": "processing"}.get(status, status)
            elif table == "order_payments":
                method = values["payment_type"].strip().lower()
                values["payment_type"] = method
                if method == "not_defined" and Decimal(values["payment_value"]) == 0:
                    continue
                if values["payment_installments"].strip() == "0":
                    values["payment_installments"] = "1"
            elif table == "order_reviews":
                review_id = values["review_id"]
                if review_id in seen_reviews:
                    continue
                seen_reviews.add(review_id)
            yield tuple(None if key in NULLABLE and not value.strip() else value for key, value in values.items())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--mock", action="store_true", help="Generate the default synthetic data")
    mode.add_argument("--csv", action="store_true", help="Load Olist CSV exports")
    parser.add_argument("--raw-dir", type=Path, default=RAW)
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args()
    sources = {}
    if args.csv:
        for table in FIELDS:
            candidates = [args.raw_dir / f"olist_{table}_dataset.csv", args.raw_dir / f"{table}.csv"]
            path = next((candidate for candidate in candidates if candidate.is_file()), None)
            if path is None:
                parser.error(f"Missing CSV for {table} in {args.raw_dir}")
            sources[table] = csv_rows(path, table)
    else:
        sources = mock(args.seed)
    dsn = os.getenv("DATABASE_URL") or psycopg.conninfo.make_conninfo(
        host="127.0.0.1", port=os.getenv("POSTGRES_PORT", "5433"), dbname="olist",
        user="olist", password=os.getenv("POSTGRES_PASSWORD", "olist_local"), connect_timeout=5,
    )
    counts = {}
    try:
        with psycopg.connect(dsn) as conn, conn.cursor() as cursor:
            cursor.execute("SET LOCAL TIME ZONE 'America/Sao_Paulo'")
            for table, rows in sources.items():
                columns = [name for name, _ in field_mapping(table)]
                statement = sql.SQL("COPY {} ({}) FROM STDIN").format(
                    sql.Identifier("public", table), sql.SQL(", ").join(map(sql.Identifier, columns)))
                with cursor.copy(statement) as copy:
                    for row in rows:
                        copy.write_row(row)
                counts[table] = cursor.rowcount
    except (psycopg.Error, OSError, ValueError, ArithmeticError, csv.Error) as exc:
        parser.exit(1, f"Load rolled back: {exc}\n")
    for table, count in counts.items():
        print(f"{table}: {count:,}")


if __name__ == "__main__":
    main()
