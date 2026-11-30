-- Step 3 (FOCUS 1.x export, Athena or BigQuery): usage, price and mix effects per (ServiceName, SkuId, PricingUnit).
-- Usage rows only. Quantity = PricingQuantity (the quantity the price applies to). Portable SQL.
-- For common keys:  usage_effect = (qB - qA) * pA   price_effect = (pB - pA) * qB   (sum = cB - cA exactly)
WITH lines AS (
  SELECT
    CASE
      WHEN ChargePeriodStart >= TIMESTAMP '{{A_START}} 00:00:00' AND ChargePeriodStart < TIMESTAMP '{{A_END}} 00:00:00' THEN 'A'
      WHEN ChargePeriodStart >= TIMESTAMP '{{B_START}} 00:00:00' AND ChargePeriodStart < TIMESTAMP '{{B_END}} 00:00:00' THEN 'B'
    END AS period,
    ServiceName AS service,
    SkuId AS sku_id,
    PricingUnit AS unit,
    CAST(ChargePeriodStart AS DATE) AS day,
    COALESCE(PricingQuantity, 0) AS qty,
    {{COST}} AS cost
  FROM {{TABLE}}
  WHERE ChargePeriodStart >= TIMESTAMP '{{A_START}} 00:00:00'
    AND ChargePeriodStart <  TIMESTAMP '{{B_END}} 00:00:00'
    AND ChargeCategory = 'Usage'
),
agg AS (
  SELECT
    service, sku_id, unit,
    SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}} AS a_cost,
    SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}} AS b_cost,
    SUM(CASE WHEN period = 'A' THEN qty ELSE 0 END) / {{A_DAYS}} AS a_qty,
    SUM(CASE WHEN period = 'B' THEN qty ELSE 0 END) / {{B_DAYS}} AS b_qty,
    COUNT(DISTINCT CASE WHEN period = 'B' AND cost <> 0 THEN day END) AS b_days_active
  FROM lines
  WHERE period IS NOT NULL
  GROUP BY service, sku_id, unit
),
classified AS (
  SELECT agg.*,
    CASE
      WHEN a_cost = 0 AND a_qty = 0 THEN 'new'
      WHEN b_cost = 0 AND b_qty = 0 THEN 'removed'
      WHEN a_qty = 0 OR b_qty = 0 THEN 'no_quantity'
      ELSE 'common'
    END AS status
  FROM agg
)
SELECT
  service, sku_id, unit, status,
  ROUND(a_cost, 2) AS a_cost_per_day,
  ROUND(b_cost, 2) AS b_cost_per_day,
  ROUND(b_cost - a_cost, 2) AS delta_per_day,
  ROUND(CASE WHEN status = 'common' THEN (b_qty - a_qty) * (a_cost / NULLIF(a_qty, 0)) ELSE 0 END, 2) AS usage_effect,
  ROUND(CASE WHEN status = 'common' THEN (b_cost / NULLIF(b_qty, 0) - a_cost / NULLIF(a_qty, 0)) * b_qty ELSE 0 END, 2) AS price_effect,
  ROUND(CASE WHEN status = 'common' THEN 0 ELSE b_cost - a_cost END, 2) AS mix_effect,
  ROUND(a_qty, 3) AS a_qty_per_day,
  ROUND(b_qty, 3) AS b_qty_per_day,
  b_days_active
FROM classified
WHERE ABS(b_cost - a_cost) >= 0.01
ORDER BY ABS(b_cost - a_cost) DESC
LIMIT 200
