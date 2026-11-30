-- Step 4 (GCP billing export, BigQuery): which projects and resources carry the delta for one driver.
-- resource.name and resource.global_name exist only in the DETAILED export (gcp_billing_export_resource_v1_*).
-- On the standard export, replace both by '' and you still get the per-project split.
-- first_seen inside B = a new resource: match that date against deploys.
WITH lines AS (
  SELECT
    CASE
      WHEN usage_start_time >= TIMESTAMP '{{A_START}} 00:00:00' AND usage_start_time < TIMESTAMP '{{A_END}} 00:00:00' THEN 'A'
      WHEN usage_start_time >= TIMESTAMP '{{B_START}} 00:00:00' AND usage_start_time < TIMESTAMP '{{B_END}} 00:00:00' THEN 'B'
    END AS period,
    project.id AS project_id,
    resource.global_name AS resource_global_name,
    resource.name AS resource_name,
    DATE(usage_start_time) AS day,
    {{COST}} AS cost
  FROM {{TABLE}}
  WHERE DATE(_PARTITIONTIME) >= DATE '{{A_START}}'
    AND usage_start_time >= TIMESTAMP '{{A_START}} 00:00:00'
    AND usage_start_time <  TIMESTAMP '{{B_END}} 00:00:00'
    AND cost_type = 'regular'
    AND service.description LIKE '{{SERVICE}}'
    AND sku.description LIKE '{{DETAIL}}'
)
SELECT
  project_id,
  resource_global_name,
  ANY_VALUE(resource_name) AS resource_name,
  ROUND(SUM(IF(period = 'A', cost, 0)) / {{A_DAYS}}, 2) AS a_cost_per_day,
  ROUND(SUM(IF(period = 'B', cost, 0)) / {{B_DAYS}}, 2) AS b_cost_per_day,
  ROUND(SUM(IF(period = 'B', cost, 0)) / {{B_DAYS}} - SUM(IF(period = 'A', cost, 0)) / {{A_DAYS}}, 2) AS delta_per_day,
  MIN(IF(cost != 0, day, NULL)) AS first_seen,
  MAX(IF(cost != 0, day, NULL)) AS last_seen
FROM lines
WHERE period IS NOT NULL
GROUP BY project_id, resource_global_name
ORDER BY ABS(SUM(IF(period = 'B', cost, 0)) / {{B_DAYS}} - SUM(IF(period = 'A', cost, 0)) / {{A_DAYS}}) DESC
LIMIT 50
