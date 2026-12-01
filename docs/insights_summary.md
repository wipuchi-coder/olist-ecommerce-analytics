# Información empresarial de la demostración sintética Olist

PostgreSQL 16.16, semilla 42, 60,000 pedidos comprados durante 2024–2026. Los valores monetarios están en BRL. Estos son resultados observados de la simulación y no describen el negocio real de Olist.

|Consulta|muestra medida|Interpretación|
| --- | --- | --- |
| Q1 · Retención | En enero de 2024, 708 compradores realizaron su primera compra entregada. Regresaron 15 en el mes 1 (2.12%) y 16 en el mes 2 (2.26%). | Cada comprador cuenta una vez por mes aunque aparezca en varios registros de cliente. Un último mes parcial puede subestimar la retención. |
|Q2 · Retrasos|Los pedidos puntuales promediaron 4.41 estrellas y un 1.96% de reseñas de una estrella (38,643 pedidos). Los retrasos leves promediaron 3.48 y 9.54% (7,547); los retrasos severos promediaron 2.50 y 31.25% (4,976).|El generador aumenta las probabilidades de que los pedidos tardíos reciban puntuaciones bajas. La diferencia observada es descriptiva.|
| Q3 · Pareto | 10 de 13 categorías (76.92%) alcanzaron el 81.09% de los R$16,104,430.00 de GMV de mercancía entregada. `livros` lideró con R$1,549,472.08. | El umbral incluye la categoría que eleva el acumulado por encima del 80%. El flete queda excluido. |
|Q4 · Vendedores|El vendedor `s0365` ocupó el primer lugar en BA con R$ 26,756.84 GMV en 87 pedidos entregados y un 81.61% de entrega a tiempo.|El ranking prioriza GMV y utiliza la puntualidad para romper empates.|
| Q5 · Recompra | 12,739 compradores hicieron al menos dos compras entregadas. El cuartil 1 promedió 3.88 compras y 188.60 días entre ellas; el cuartil 4 promedió 2.00 compras y 626.76 días. | La frecuencia se calcula sobre toda la ventana de observación. La media de intervalos asigna el mismo peso a cada comprador. |
| Q6 · Pagos | Las tarjetas de crédito en 2–3 cuotas representaron 18,789 pedidos, un importe medio pagado de R$318.19 y 3.03% de cancelaciones. Boleto representó 10,270 pedidos con R$318.48 de importe medio. | El tipo se determina por el pago de mayor valor. La banda de cuotas usa el número máximo de cuotas del pedido. |
|Q7 · Logística|SP → SP promedió R$ 23.42 de flete, 7.60 días y 22.06% de retraso (16,677 rutas de pedidos). SP → RJ promedió R$ 42.34, 11.25 días y 28.75% de retraso (1,541).|El flete se suma por pedido y par de estados. Un pedido que abarque varios estados de vendedor puede contribuir a más de una ruta.|
|Q8 · Mensual GMV|Diciembre de 2026 alcanzó R$ 539,985.98 (+5.54% intermensual) con una media trimestral de R$ 534,091.32. Noviembre fue de R$ 511,660.86 (−7.08% intermensual).|El GMV mensual está agrupado por el calendario de compras en São Paulo y utiliza pedidos entregados.|

## Conciliación y controles

- El GMV bruto de artículos fue de R$ 17,316,032.78. El flete fue de R$ 1,825,000.16. La suma de ambos y el total del pago ascendieron a R$ 19,141,032.94 en la carga sintética.
- El GMV por categoría de Q3 y el GMV mensual de Q8 suman R$ 16,104,430.00. Los perfiles de pago Q6 suman 60,000 pedidos.
- Las 36 cohortes comienzan en 100% con una fila por cohorte y mes de actividad. El umbral de Pareto alcanza el 80% en importes no redondeados. Todos los vendedores clasificados cumplieron con el mínimo de 20 pedidos y los cuatro grupos de frecuencia difieren en tamaño como máximo en un comprador.
