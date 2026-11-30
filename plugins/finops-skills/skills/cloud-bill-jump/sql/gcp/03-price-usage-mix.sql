-- Step 3 (GCP billing export, BigQuery): split the daily-average delta per (service, SKU, pricing unit) into
-- usage, price and mix effects. Regular cost only (tax, adjustments, rounding are in check 01).
-- The COST placeholder defaults to cost + credits, so a CUD or sustained-use credit that disappears shows as a PRICE effect.
-- For common keys:  usage_effect = (qB - qA) * pA   price_effect = (pB - pA) * qB   (sum = cB - cA exactly)
WITH lines AS (
  SELECT
    CASE
      WHEN usage_start_time >= TIMESTAMP '{{A_START}} 00:00:00' AND usage_start_time < TIMESTAMP '{{A_END}} 00:00:00' THEN 'A'
      WHEN usage_start_time >= TIMESTAMP '{{B_START}} 00:00:00' AND usage_start_time < TIMESTAMP '{{B_END}} 00:00:00' THEN 'B'
    END AS period,
    service.description AS service,
    sku.id AS sku_id,
    sku.description AS sku,
    usage.pricing_unit AS unit,
    DATE(usage_start_time) AS day,
    usage.amount_in_pricing_units AS qty,
    {{COST}} AS cost
  FROM {{TABLE}}
  WHERE DATE(_PARTITIONTIME) >= DATE '{{A_START}}'
    AND usage_start_time >= TIMESTAMP '{{A_START}} 00:00:00'
    AND usage_start_time <  TIMESTAMP '{{B_END}} 00:00:00'
    AND cost_type = 'regular'
),
agg AS (
  SELECT
    service, sku_id, ANY_VALUE(sku) AS sku, unit,
    SUM(IF(period = 'A', cost, 0)) / {{A_DAYS}} AS a_cost,
    SUM(IF(period = 'B', cost, 0)) / {{B_DAYS}} AS b_cost,
    SUM(IF(period = 'A', qty, 0)) / {{A_DAYS}} AS a_qty,
    SUM(IF(period = 'B', qty, 0)) / {{B_DAYS}} AS b_qty,
    COUNT(DISTINCT IF(period = 'B' AND cost != 0, day, NULL)) AS b_days_active
  FROM lines
  WHERE period IS NOT NULL
  GROUP BY service, sku_id, unit
),
classified AS (
  SELECT *,
    CASE
      WHEN a_cost = 0 AND IFNULL(a_qty, 0) = 0 THEN 'new'
      WHEN b_cost = 0 AND IFNULL(b_qty, 0) = 0 THEN 'removed'
      WHEN IFNULL(a_qty, 0) = 0 OR IFNULL(b_qty, 0) = 0 THEN 'no_quantity'
      ELSE 'common'
    END AS status
  FROM agg
)
SELECT
  service, sku, unit, status,
  ROUND(a_cost, 2) AS a_cost_per_day,
  ROUND(b_cost, 2) AS b_cost_per_day,
  ROUND(b_cost - a_cost, 2) AS delta_per_day,
  ROUND(IF(status = 'common', (b_qty - a_qty) * SAFE_DIVIDE(a_cost, a_qty), 0), 2) AS usage_effect,
  ROUND(IF(status = 'common', (SAFE_DIVIDE(b_cost, b_qty) - SAFE_DIVIDE(a_cost, a_qty)) * b_qty, 0), 2) AS price_effect,
  ROUND(IF(status = 'common', 0, b_cost - a_cost), 2) AS mix_effect,
  ROUND(a_qty, 3) AS a_qty_per_day,
  ROUND(b_qty, 3) AS b_qty_per_day,
  ROUND(SAFE_DIVIDE(a_cost, a_qty), 6) AS a_unit_cost,
  ROUND(SAFE_DIVIDE(b_cost, b_qty), 6) AS b_unit_cost,
  b_days_active,
  sku_id
FROM classified
WHERE ABS(b_cost - a_cost) >= 0.01
ORDER BY ABS(b_cost - a_cost) DESC
LIMIT 200
