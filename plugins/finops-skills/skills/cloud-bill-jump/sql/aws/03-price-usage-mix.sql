-- Step 3 (AWS CUR 2.0, Athena): split the daily-average delta per (service, usage type) into usage, price and mix effects.
-- Usage lines only (Usage, DiscountedUsage, SavingsPlanCoveredUsage). SavingsPlanNegation is excluded on purpose:
-- its usage amount is negative and would cancel the covered quantity. Fees, credits, tax are in check 01.
-- For common keys:  usage_effect = (qB - qA) * pA   price_effect = (pB - pA) * qB   (sum = cB - cA exactly)
-- p = cost / quantity, everything per day. One usage type has one unit, so quantities are comparable.
WITH lines AS (
  SELECT
    CASE
      WHEN line_item_usage_start_date >= TIMESTAMP '{{A_START}} 00:00:00'
       AND line_item_usage_start_date <  TIMESTAMP '{{A_END}} 00:00:00' THEN 'A'
      WHEN line_item_usage_start_date >= TIMESTAMP '{{B_START}} 00:00:00'
       AND line_item_usage_start_date <  TIMESTAMP '{{B_END}} 00:00:00' THEN 'B'
    END AS period,
    line_item_product_code AS service,
    line_item_usage_type AS usage_type,
    CAST(line_item_usage_start_date AS DATE) AS day,
    line_item_usage_amount AS qty,
    {{COST}} AS cost
  FROM {{TABLE}}
  WHERE billing_period BETWEEN substr('{{A_START}}', 1, 7) AND substr('{{B_END}}', 1, 7)
    AND line_item_usage_start_date >= TIMESTAMP '{{A_START}} 00:00:00'
    AND line_item_usage_start_date <  TIMESTAMP '{{B_END}} 00:00:00'
    AND line_item_line_item_type IN ('Usage', 'DiscountedUsage', 'SavingsPlanCoveredUsage')
),
agg AS (
  SELECT
    service,
    usage_type,
    SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}} AS a_cost,
    SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}} AS b_cost,
    SUM(CASE WHEN period = 'A' THEN qty ELSE 0 END) / {{A_DAYS}} AS a_qty,
    SUM(CASE WHEN period = 'B' THEN qty ELSE 0 END) / {{B_DAYS}} AS b_qty,
    COUNT(DISTINCT CASE WHEN period = 'B' AND cost <> 0 THEN day END) AS b_days_active
  FROM lines
  WHERE period IS NOT NULL
  GROUP BY service, usage_type
),
classified AS (
  SELECT *,
    CASE
      WHEN a_cost = 0 AND a_qty = 0 THEN 'new'
      WHEN b_cost = 0 AND b_qty = 0 THEN 'removed'
      WHEN a_qty = 0 OR b_qty = 0 THEN 'no_quantity'
      ELSE 'common'
    END AS status
  FROM agg
)
SELECT
  service,
  usage_type,
  status,
  ROUND(a_cost, 2) AS a_cost_per_day,
  ROUND(b_cost, 2) AS b_cost_per_day,
  ROUND(b_cost - a_cost, 2) AS delta_per_day,
  ROUND(CASE WHEN status = 'common' THEN (b_qty - a_qty) * (a_cost / NULLIF(a_qty, 0)) ELSE 0 END, 2) AS usage_effect,
  ROUND(CASE WHEN status = 'common' THEN (b_cost / NULLIF(b_qty, 0) - a_cost / NULLIF(a_qty, 0)) * b_qty ELSE 0 END, 2) AS price_effect,
  ROUND(CASE WHEN status = 'common' THEN 0 ELSE b_cost - a_cost END, 2) AS mix_effect,
  ROUND(a_qty, 2) AS a_qty_per_day,
  ROUND(b_qty, 2) AS b_qty_per_day,
  CASE WHEN a_qty <> 0 THEN ROUND(a_cost / NULLIF(a_qty, 0), 6) END AS a_unit_cost,
  CASE WHEN b_qty <> 0 THEN ROUND(b_cost / NULLIF(b_qty, 0), 6) END AS b_unit_cost,
  b_days_active
FROM classified
WHERE ABS(b_cost - a_cost) >= 0.01
ORDER BY ABS(b_cost - a_cost) DESC
LIMIT 200
