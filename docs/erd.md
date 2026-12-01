# Modelo relacional

```mermaid
erDiagram
    customers ||..o{ orders : "places"
    orders ||--o{ order_items : "contains"
    orders ||--o{ order_payments : "has"
    orders ||..o{ order_reviews : "receives"
    products ||..o{ order_items : "identifies"
    sellers ||..o{ order_items : "fulfills"
    customers {
        varchar customer_id PK
        varchar customer_unique_id
        varchar(10) zip_code_prefix
        varchar city
        char(2) state
    }
    sellers {
        varchar seller_id PK
        varchar(10) zip_code_prefix
        varchar city
        char(2) state
    }
    products {
        varchar product_id PK
        varchar category_name
        int weight_g
        int length_cm
        int height_cm
        int width_cm
    }
    orders {
        varchar order_id PK
        varchar customer_id FK
        varchar order_status
        timestamptz purchase_ts
        timestamptz approved_ts
        timestamptz delivered_carrier_ts
        timestamptz delivered_customer_ts
        timestamptz estimated_delivery_ts
    }
    order_items {
        varchar order_id PK, FK
        int order_item_id PK
        varchar product_id FK
        varchar seller_id FK
        timestamptz shipping_limit_ts
        numeric price "numeric(10,2)"
        numeric freight_value "numeric(10,2)"
    }
    order_payments {
        varchar order_id PK, FK
        int payment_sequential PK
        varchar payment_type
        int payment_installments
        numeric payment_value "numeric(10,2)"
    }
    order_reviews {
        varchar review_id PK
        varchar order_id FK
        int review_score
        timestamptz review_creation_ts
    }
```

El ID de cliente identifica un registro de cliente de origen. La identificación única del cliente vincula registros que pertenecen al mismo comprador. Las filas secundarias para artículos, pagos y reseñas son opcionales.
