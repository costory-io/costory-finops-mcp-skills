-- Step 4 (AWS CUR 2.0, Athena): which accounts and resources carry the delta for one driver, and when each first appeared.
-- Needs the export option INCLUDE_RESOURCES (adds line_item_resource_id). Without it, replace
-- line_item_resource_id by '' and you still get the per-account split.
-- first_seen inside B = a new resource: match that date against deploys.
WITH lines AS (
  SELECT
    CASE
      WHEN line_item_usage_start_date >= TIMESTAMP '{{A_START}} 00:00:00'
       AND line_item_usage_start_date <  TIMESTAMP '{{A_END}} 00:00:00' THEN 'A'
      WHEN line_item_usage_start_date >= TIMESTAMP '{{B_START}} 00:00:00'
       AND line_item_usage_start_date <  TIMESTAMP '{{B_END}} 00:00:00' THEN 'B'
    END AS period,
    line_item_usage_account_id AS account_id,
    line_item_resource_id AS resource_id,
    CAST(line_item_usage_start_date AS DATE) AS day,
    {{COST}} AS cost
  FROM {{TABLE}}
  WHERE billing_period BETWEEN substr('{{A_START}}', 1, 7) AND substr('{{B_END}}', 1, 7)
    AND line_item_usage_start_date >= TIMESTAMP '{{A_START}} 00:00:00'
    AND line_item_usage_start_date <  TIMESTAMP '{{B_END}} 00:00:00'
    AND line_item_line_item_type IN ('Usage', 'DiscountedUsage', 'SavingsPlanCoveredUsage')
    AND line_item_product_code LIKE '{{SERVICE}}'
    AND line_item_usage_type LIKE '{{DETAIL}}'
)
SELECT
  account_id,
  resource_id,
  ROUND(SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}}, 2) AS a_cost_per_day,
  ROUND(SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}}, 2) AS b_cost_per_day,
  ROUND(SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}}
      - SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}}, 2) AS delta_per_day,
  MIN(CASE WHEN cost <> 0 THEN day END) AS first_seen,
  MAX(CASE WHEN cost <> 0 THEN day END) AS last_seen
FROM lines
WHERE period IS NOT NULL
GROUP BY account_id, resource_id
ORDER BY ABS(SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}}
           - SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}}) DESC
LIMIT 50
