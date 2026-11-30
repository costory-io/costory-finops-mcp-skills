-- Step 4 (GCP billing export, BigQuery): daily series for one driver, to find the first day of the step.
-- The SERVICE and DETAIL placeholders are LIKE patterns on service.description and sku.description ('%' = all).
-- crosses_midpoint = the day is closer to the B level than to the A level.
WITH daily AS (
  SELECT
    DATE(usage_start_time) AS day,
    SUM({{COST}}) AS cost,
    SUM(usage.amount_in_pricing_units) AS qty
  FROM {{TABLE}}
  WHERE DATE(_PARTITIONTIME) >= DATE '{{A_START}}'
    AND usage_start_time >= TIMESTAMP '{{A_START}} 00:00:00'
    AND usage_start_time <  TIMESTAMP '{{B_END}} 00:00:00'
    AND cost_type = 'regular'
    AND service.description LIKE '{{SERVICE}}'
    AND sku.description LIKE '{{DETAIL}}'
  GROUP BY day
),
levels AS (
  SELECT
    SUM(IF(day >= DATE '{{A_START}}' AND day < DATE '{{A_END}}', cost, 0)) / {{A_DAYS}} AS a_level,
    SUM(IF(day >= DATE '{{B_START}}' AND day < DATE '{{B_END}}', cost, 0)) / {{B_DAYS}} AS b_level
  FROM daily
)
SELECT
  d.day,
  ROUND(d.cost, 2) AS cost,
  ROUND(d.qty, 3) AS qty,
  ROUND(SAFE_DIVIDE(d.cost, d.qty), 6) AS unit_cost,
  ROUND(d.cost - LAG(d.cost) OVER (ORDER BY d.day), 2) AS day_over_day,
  ROUND(l.a_level, 2) AS a_level,
  ROUND(l.b_level, 2) AS b_level,
  ABS(d.cost - l.b_level) < ABS(d.cost - l.a_level) AS crosses_midpoint
FROM daily d CROSS JOIN levels l
ORDER BY d.day
