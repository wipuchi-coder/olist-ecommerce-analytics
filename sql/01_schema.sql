CREATE TABLE public.customers (
    customer_id varchar PRIMARY KEY,
    customer_unique_id varchar NOT NULL,
    zip_code_prefix varchar(10) NOT NULL,
    city varchar NOT NULL,
    state char(2) NOT NULL CHECK (state ~ '^[A-Za-z]{2}$')
);
COMMENT ON TABLE public.customers IS 'Order-scoped customer records and their shipping locations.';
COMMENT ON COLUMN public.customers.customer_id IS 'Order-scoped source customer identifier.';
COMMENT ON COLUMN public.customers.customer_unique_id IS 'Stable buyer identity shared across customer records.';
COMMENT ON COLUMN public.customers.zip_code_prefix IS 'Postal prefix stored as text to retain leading zeroes.';
COMMENT ON COLUMN public.customers.city IS 'Source city name.';
COMMENT ON COLUMN public.customers.state IS 'Two-letter Brazilian state code.';

CREATE TABLE public.sellers (
    seller_id varchar PRIMARY KEY,
    zip_code_prefix varchar(10) NOT NULL,
    city varchar NOT NULL,
    state char(2) NOT NULL CHECK (state ~ '^[A-Za-z]{2}$')
);
COMMENT ON TABLE public.sellers IS 'Marketplace seller locations.';
COMMENT ON COLUMN public.sellers.seller_id IS 'Source seller identifier.';
COMMENT ON COLUMN public.sellers.zip_code_prefix IS 'Postal prefix stored as text.';
COMMENT ON COLUMN public.sellers.city IS 'Source seller city.';
COMMENT ON COLUMN public.sellers.state IS 'Two-letter Brazilian state code.';

CREATE TABLE public.products (
    product_id varchar PRIMARY KEY,
    category_name varchar,
    weight_g int CHECK (weight_g >= 0),
    length_cm int CHECK (length_cm > 0),
    height_cm int CHECK (height_cm > 0),
    width_cm int CHECK (width_cm > 0)
);
COMMENT ON TABLE public.products IS 'Product catalog and physical measurements.';
COMMENT ON COLUMN public.products.product_id IS 'Source product identifier.';
COMMENT ON COLUMN public.products.category_name IS 'Optional raw category label.';
COMMENT ON COLUMN public.products.weight_g IS 'Weight in grams.';
COMMENT ON COLUMN public.products.length_cm IS 'Length in centimeters.';
COMMENT ON COLUMN public.products.height_cm IS 'Height in centimeters.';
COMMENT ON COLUMN public.products.width_cm IS 'Width in centimeters.';

CREATE TABLE public.orders (
    order_id varchar PRIMARY KEY,
    customer_id varchar NOT NULL REFERENCES public.customers(customer_id),
    order_status varchar NOT NULL CHECK (order_status IN ('delivered','shipped','canceled','invoiced','processing','unavailable')),
    purchase_ts timestamptz NOT NULL,
    approved_ts timestamptz,
    delivered_carrier_ts timestamptz,
    delivered_customer_ts timestamptz,
    estimated_delivery_ts timestamptz NOT NULL
);
COMMENT ON TABLE public.orders IS 'One row per order and its lifecycle timestamps.';
COMMENT ON COLUMN public.orders.order_id IS 'Source order identifier.';
COMMENT ON COLUMN public.orders.customer_id IS 'Customer record associated with the order.';
COMMENT ON COLUMN public.orders.order_status IS 'Current order lifecycle status.';
COMMENT ON COLUMN public.orders.purchase_ts IS 'Instant of purchase.';
COMMENT ON COLUMN public.orders.approved_ts IS 'Optional payment approval instant.';
COMMENT ON COLUMN public.orders.delivered_carrier_ts IS 'Optional handoff instant.';
COMMENT ON COLUMN public.orders.delivered_customer_ts IS 'Optional customer delivery instant.';
COMMENT ON COLUMN public.orders.estimated_delivery_ts IS 'Promised delivery instant.';

CREATE TABLE public.order_items (
    order_id varchar NOT NULL REFERENCES public.orders(order_id),
    order_item_id int NOT NULL CHECK (order_item_id >= 1),
    product_id varchar NOT NULL REFERENCES public.products(product_id),
    seller_id varchar NOT NULL REFERENCES public.sellers(seller_id),
    shipping_limit_ts timestamptz NOT NULL,
    price numeric(10,2) NOT NULL CHECK (price >= 0 AND price <> 'NaN'::numeric),
    freight_value numeric(10,2) NOT NULL CHECK (freight_value >= 0 AND freight_value <> 'NaN'::numeric),
    PRIMARY KEY (order_id, order_item_id)
);
COMMENT ON TABLE public.order_items IS 'One row per item position in an order.';
COMMENT ON COLUMN public.order_items.order_id IS 'Parent order identifier.';
COMMENT ON COLUMN public.order_items.order_item_id IS 'Position within the order.';
COMMENT ON COLUMN public.order_items.product_id IS 'Item product.';
COMMENT ON COLUMN public.order_items.seller_id IS 'Seller fulfilling the item.';
COMMENT ON COLUMN public.order_items.shipping_limit_ts IS 'Deadline for seller dispatch.';
COMMENT ON COLUMN public.order_items.price IS 'Item merchandise value in BRL.';
COMMENT ON COLUMN public.order_items.freight_value IS 'Item freight charge in BRL.';

CREATE TABLE public.order_payments (
    order_id varchar NOT NULL REFERENCES public.orders(order_id),
    payment_sequential int NOT NULL CHECK (payment_sequential >= 1),
    payment_type varchar NOT NULL CHECK (payment_type IN ('credit_card','boleto','voucher','debit_card')),
    payment_installments int NOT NULL CHECK (payment_installments >= 1),
    payment_value numeric(10,2) NOT NULL CHECK (payment_value >= 0 AND payment_value <> 'NaN'::numeric),
    PRIMARY KEY (order_id, payment_sequential)
);
COMMENT ON TABLE public.order_payments IS 'One row per payment sequence within an order.';
COMMENT ON COLUMN public.order_payments.order_id IS 'Parent order identifier.';
COMMENT ON COLUMN public.order_payments.payment_sequential IS 'Payment sequence within the order.';
COMMENT ON COLUMN public.order_payments.payment_type IS 'Payment method.';
COMMENT ON COLUMN public.order_payments.payment_installments IS 'Installment count for this payment.';
COMMENT ON COLUMN public.order_payments.payment_value IS 'Value of this payment in BRL.';

CREATE TABLE public.order_reviews (
    review_id varchar PRIMARY KEY,
    order_id varchar NOT NULL REFERENCES public.orders(order_id),
    review_score int NOT NULL CHECK (review_score BETWEEN 1 AND 5),
    review_creation_ts timestamptz NOT NULL
);
COMMENT ON TABLE public.order_reviews IS 'One row per review associated with an order.';
COMMENT ON COLUMN public.order_reviews.review_id IS 'Source review identifier.';
COMMENT ON COLUMN public.order_reviews.order_id IS 'Order reviewed.';
COMMENT ON COLUMN public.order_reviews.review_score IS 'Customer score from one to five stars.';
COMMENT ON COLUMN public.order_reviews.review_creation_ts IS 'Review creation instant.';
