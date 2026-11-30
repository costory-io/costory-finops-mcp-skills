-- Step 4 (AWS CUR 2.0, Athena): daily series for one driver, to find the first day of the step.
-- The SERVICE and DETAIL placeholders are LIKE patterns on line_item_product_code and line_item_usage_type ('%' = all).
-- crosses_midpoint = the day is closer to the B level than to the A level. The first TRUE day after a run of
-- FALSE days is the candidate step day; confirm it with the day-over-day jump.
WITH lines AS (
  SELECT
    CAST(line_item_usage_start_date AS DATE) AS day,
    line_item_usage_amount AS qty,
    {{COST}} AS cost
  FROM {{TABLE}}
  WHERE billing_period BETWEEN substr('{{A_START}}', 1, 7) AND substr('{{B_END}}', 1, 7)
    AND line_item_usage_start_date >= TIMESTAMP '{{A_START}} 00:00:00'
    AND line_item_usage_start_date <  TIMESTAMP '{{B_END}} 00:00:00'
    AND line_item_line_item_type IN ('Usage', 'DiscountedUsage', 'SavingsPlanCoveredUsage')
    AND line_item_product_code LIKE '{{SERVICE}}'
    AND line_item_usage_type LIKE '{{DETAIL}}'
),
daily AS (
  SELECT day, SUM(cost) AS cost, SUM(qty) AS qty FROM lines GROUP BY day
),
levels AS (
  SELECT
    SUM(CASE WHEN day >= DATE '{{A_START}}' AND day < DATE '{{A_END}}' THEN cost ELSE 0 END) / {{A_DAYS}} AS a_level,
    SUM(CASE WHEN day >= DATE '{{B_START}}' AND day < DATE '{{B_END}}' THEN cost ELSE 0 END) / {{B_DAYS}} AS b_level
  FROM daily
)
SELECT
  d.day,
  ROUND(d.cost, 2) AS cost,
  ROUND(d.qty, 2) AS qty,
  CASE WHEN d.qty <> 0 THEN ROUND(d.cost / d.qty, 6) END AS unit_cost,
  ROUND(d.cost - LAG(d.cost) OVER (ORDER BY d.day), 2) AS day_over_day,
  ROUND(l.a_level, 2) AS a_level,
  ROUND(l.b_level, 2) AS b_level,
  ABS(d.cost - l.b_level) < ABS(d.cost - l.a_level) AS crosses_midpoint
FROM daily d CROSS JOIN levels l
ORDER BY d.day
