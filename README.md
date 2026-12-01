> 🌐 **Idioma / Language:** [🇪🇸 Español](README.md) | [🇺🇸 English](README.en.md)

# Análisis de rendimiento y retención del comercio electrónico

Este proyecto de portafolio en PostgreSQL 16 se inspira en el conjunto de datos público [Brazilian E-Commerce by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce). Responde a las preguntas del mercado sobre la retención de compradores, el valor de la mercancía entregada, los perfiles de pago, el desempeño del vendedor y la confiabilidad del envío. La demostración reproducible utiliza datos sintéticos de la semilla 42. Los datos y los hallazgos no representan las operaciones reales de Olist.

## Canalización de datos y esquema en estrella

El cargador Python transmite filas a través de psycopg COPY en una sola transacción. Siete tablas de origen normalizadas tienen claves primarias y foráneas, estados y rangos numéricos. La capa de preparación normaliza la geografía y los nombres de las categorías y calcula los días de entrega y retraso transcurridos. La capa de análisis expone dos tablas de hechos con granularidades distintas.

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

Las claves de dimensión lógica se muestran arriba. PostgreSQL aplica las claves físicas en el [modelo relacional](docs/erd.md). Utilice la tabla de hechos de pedidos para retenciones, pagos y reseñas, y la tabla de hechos de artículos para métricas de productos o vendedores. `customer_id` identifica un registro de cliente de origen; `customer_unique_id` identifica a un comprador en esos registros. El valor bruto de mercancía (GMV) del informe excluye el flete y utiliza pedidos entregados. Las fechas de compra y los límites mensuales utilizan `America/Sao_Paulo`.

La tabla de hechos de pedidos agrega artículos y pagos por separado y conserva la reseña más reciente antes de las uniones. El método de pago principal proviene del pago de mayor valor; la secuencia más baja rompe los empates. Las duraciones y retrasos de entrega son NULL cuando la marca de tiempo de entrega falta o no es válida.

## Calidad y conciliación de datos

|Control|Resultado verificado|
| --- | ---: |
|Registros de clientes/identidades de compradores| 45,000 / 38,000 |
|Vendedores / productos| 800 / 1,500 |
|Pedidos/artículos| 60,000 / 72,000 |
|Secuencias de pago/revisiones| 65,000 / 55,000 |
|Claves duplicadas/dimensiones faltantes después de las uniones| 0 / 0 |
|Valor de la mercancía del artículo/flete| R$17,316,032.78 / R$1,825,000.16 |
| Valor bruto de artículos y total pagado | R$19,141,032.94 cada uno |
| GMV de mercancía entregada, por categorías y por meses | R$16,104,430.00 en cada desglose |

Las [verificaciones de carga](sql/checks/02_mock_counts.sql) y la [conciliación dimensional](sql/checks/03_reconciliation.sql) generan errores en una aserción fallida. La conciliación verifica el detalle del artículo con las cuatro dimensiones y el detalle del pedido con su fecha y las dimensiones del cliente.

## Hallazgos comerciales clave

|Consulta|Resultado observado|
| --- | --- |
| Q1 · Retención | 15 de 708 compradores de enero de 2024 regresaron en el mes 1 (2.12%). |
|Q2 · Calificación por retraso|Los pedidos puntuales promediaron 4.41 estrellas, frente a 3.48 para retrasos leves y 2.50 para retrasos graves.|
|Q3 · Categoría Pareto|10 de 13 categorías generaron el 81.09% del GMV entregado.|
| Q4 · Clasificación de vendedores | El vendedor `s0365` lideró BA con R$26,756.84 en 87 pedidos entregados y una puntualidad del 81.61%. |
| Q5 · Frecuencia de compra | 12,739 compradores hicieron compras recurrentes. La media entre compras fue de 188.60 días en el cuartil 1 y 626.76 días en el cuartil 4. |
| Q6 · Pagos | Las tarjetas de crédito en 2–3 cuotas representaron 18,789 pedidos, con un importe medio pagado de R$318.19. |
|Q7 · Rutas de envío|SP → RJ promedió R$ 42.34 en flete y 11.25 días, versus R$ 23.42 y 7.60 días para SP → SP.|
|Q8 · Crecimiento mensual|El GMV entregado en diciembre de 2026 fue de R$ 539,985.98 (+5.54% intermensual), con una media de tres meses de R$ 534,091.32.|

Consulte [muestras medidas y definiciones](docs/insights_summary.md) y las [ocho consultas comerciales](sql/04_business_queries.sql).

## Ajuste de rendimiento SQL

La evaluación inicial seleccionó Q7, Q4 y Q1 como las tres más caras de ocho consultas. La tabla muestra el mediana del tiempo de ejecución de tres mediciones en caliente por fase en PostgreSQL 16.16, después de un calentamiento. Las rutas de acceso originales permanecieron iguales después de la creación del índice.

|Consulta|Base|Consulta original + índices|Consulta reescrita + índices|Reducción|
| --- | --- | --- | --- | ---: |
|Q1 · Retención| 209.757 ms · Seq Scan | 219.661 ms · Seq Scan | 120.045 ms · Seq Scan | 42.77% |
| Q4 · Vendedores principales | 234.880 ms · Seq Scan | 213.352 ms · Seq Scan | 138.898 ms · orders Seq Scan, items Index Only Scan | 40.86% |
|Q7 · Rutas de envío| 223.897 ms · Seq Scan | 228.302 ms · Seq Scan | 193.851 ms · Seq Scan | 13.42% |

Q1 deduplica la actividad del mes del comprador antes de la ventana de cohorte. Q4 agrupa los artículos por vendedor y pedido antes de la unión; el índice de cobertura de artículos elimina la E/S temporal y realiza el escaneo sin accesos a la tabla. Q7 elimina una unión de cliente redundante y conserva su ordenamiento externo. Las lecturas compartidas se mantuvieron en cero en todas las fases de caché precalentada. El [benchmark reproducible](sql/05_performance.sql) registra búferes y verifica la equivalencia de resultados con `EXCEPT ALL` bidireccional. Ejecútelo en la demostración local; recrea los cuatro índices que posee.

## Inicio rápido (3 comandos)

Utilice Docker Compose v2 y Python 3 con datos de venv y zona horaria en macOS, Linux o WSL. Desde la raíz del repositorio, ejecútelo en un volumen de proyecto nuevo:

```sh
docker compose up -d --wait
sh scripts/bootstrap.sh
docker compose exec -T db psql -X -U olist -d olist -v ON_ERROR_STOP=1 -f - < sql/04_business_queries.sql
```

El segundo comando crea un entorno virtual, instala psycopg, aplica el esquema, carga datos de demostración y crea vistas de preparación y analíticas. Compose vincula PostgreSQL a `127.0.0.1:5433` de forma predeterminada. Si cambia el puerto o la contraseña, exporte `POSTGRES_PORT` y `POSTGRES_PASSWORD` en el shell para que tanto Compose como el cargador los vean. `docker compose down` detiene el servicio y conserva el volumen nombrado.

Para reproducir los controles de demostración y el benchmark:

```sh
for file in sql/checks/02_mock_counts.sql sql/checks/03_reconciliation.sql sql/05_performance.sql; do
  docker compose exec -T db psql -X -U olist -d olist -v ON_ERROR_STOP=1 -f - < "$file" || break
done
```

### Importar los archivos CSV de Olist

Coloque los siete archivos de entrada en `data/raw/`. El cargador acepta nombres como `olist_orders_dataset.csv` o `orders.csv` y reconoce los encabezados de exportación oficiales, así como los nombres de los esquemas de destino. Aplique `01_schema.sql` a una base de datos nueva, instale `requirements.txt`, ejecute `python scripts/load_data.py --csv` y aplique `02_cleaning_views.sql` y `03_dimensional_model.sql`. Configure `DATABASE_URL` para una base de datos diferente.

La importación interpreta marcas de tiempo sin compensación en la hora de São Paulo. Asigna los estados de origen `created` y `approved` a `processing`, omite marcadores de posición de pago de valor cero indefinidos, asigna cuotas cero a una para la restricción de destino y conserva la primera aparición de entrada de identificadores de revisión duplicados. Los valores inesperados o las claves no válidas fallan en la transacción. Los recuentos y las cifras de referencia de este README son para la demostración inicializada.
