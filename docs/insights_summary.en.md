# Business insights from the synthetic Olist demo

PostgreSQL 16.16, seed 42, 60,000 orders purchased during 2024–2026. Monetary values are in BRL. These are observed outputs from the simulation and do not describe Olist's actual business.

| Query | Measured sample | Interpretation |
| --- | --- | --- |
| Q1 · Retention | January 2024 had 708 first-time buyers with delivered orders. 15 returned in month 1 (2.12%) and 16 in month 2 (2.26%). | A buyer counts once per month, even across multiple source customer records. A partial last month can understate retention. |
| Q2 · Delays | On-time orders averaged 4.41 stars and 1.96% one-star reviews (38,643 orders). Mild delays averaged 3.48 and 9.54% (7,547); severe delays averaged 2.50 and 31.25% (4,976). | The generator makes late orders more likely to receive low scores. The observed difference is descriptive. |
| Q3 · Pareto | 10 of 13 categories (76.92%) reached 81.09% of R$16,104,430.00 in delivered merchandise GMV. `livros` led with R$1,549,472.08. | The threshold includes the category that takes the cumulative share past 80%. Freight is excluded. |
| Q4 · Sellers | Seller `s0365` ranked first in BA with R$26,756.84 GMV across 87 delivered orders and 81.61% on-time delivery. | The ranking prioritizes GMV and uses on-time rate to break ties. |
| Q5 · Repeat purchase | 12,739 buyers made at least two delivered purchases. Quartile 1 averaged 3.88 purchases and a 188.60-day gap; quartile 4 averaged 2.00 purchases and a 626.76-day gap. | Frequency is ranked over the full observation window. The average gap weights each buyer equally. |
| Q6 · Payments | Credit card in 2–3 installments represented 18,789 orders, an average paid ticket of R$318.19, and 3.03% cancellations. Boleto represented 10,270 orders at R$318.48. | Payment type comes from the largest payment sequence. The installment band uses the maximum installment count per order. |
| Q7 · Logistics | SP → SP averaged R$23.42 freight, 7.60 days and 22.06% late (16,677 order routes). SP → RJ averaged R$42.34, 11.25 days and 28.75% late (1,541). | Freight is summed per order and state pair. An order spanning multiple seller states can contribute to more than one route. |
| Q8 · Monthly GMV | December 2026 reached R$539,985.98 (+5.54% MoM) with a three-month mean of R$534,091.32. November was R$511,660.86 (−7.08% MoM). | Monthly GMV is grouped by the purchase calendar in São Paulo and uses delivered orders. |

## Reconciliation and checks

- Raw item merchandise GMV was R$17,316,032.78. Freight was R$1,825,000.16. The sum of both and the payment total matched at R$19,141,032.94 in the synthetic load.
- Q3 category GMV and Q8 monthly GMV both sum to R$16,104,430.00. Q6 payment profiles sum to 60,000 orders.
- All 36 cohorts begin at 100% with one row per cohort and activity month. The Pareto threshold straddles 80% on unrounded amounts. All ranked sellers met the 20-order minimum, and the four frequency groups differ in size by at most one buyer.
