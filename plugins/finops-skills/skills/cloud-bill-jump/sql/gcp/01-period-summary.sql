-- Step 1 and 2 (GCP billing export, BigQuery): calendar-normalized totals per period, gross cost by cost_type
-- and credits by credits.type as separate rows. TOTAL = net (cost + credits). Periods are [start, end) on
-- usage_start_time (UTC). A is the baseline, B the period that "went up". They must not overlap.
-- Works on the standard (gcp_billing_export_v1_*) and detailed (gcp_billing_export_resource_v1_*) tables.
-- The _PARTITIONTIME line only prunes scanned bytes (lower bound only, safe for late rows); delete it if your table errors on it.
WITH base AS (
  SELECT
    CASE
      WHEN usage_start_time >= TIMESTAMP '{{A_START}} 00:00:00' AND usage_start_time < TIMESTAMP '{{A_END}} 00:00:00' THEN 'A'
      WHEN usage_start_time >= TIMESTAMP '{{B_START}} 00:00:00' AND usage_start_time < TIMESTAMP '{{B_END}} 00:00:00' THEN 'B'
    END AS period,
    DATE(usage_start_time) AS day,
    cost_type,
    cost,
    credits,
    currency
  FROM {{TABLE}}
  WHERE DATE(_PARTITIONTIME) >= DATE '{{A_START}}'
    AND usage_start_time >= TIMESTAMP '{{A_START}} 00:00:00'
    AND usage_start_time <  TIMESTAMP '{{B_END}} 00:00:00'
),
lines AS (
  SELECT period, day, currency, CONCAT('cost:', cost_type) AS bucket, cost AS amount
  FROM base WHERE period IS NOT NULL
  UNION ALL
  SELECT period, day, currency, CONCAT('credit:', IFNULL(c.type, 'UNSPECIFIED')) AS bucket, c.amount AS amount
  FROM base, UNNEST(credits) AS c WHERE period IS NOT NULL
)
SELECT
  IFNULL(bucket, 'TOTAL (net)') AS charge_bucket,
  ROUND(SUM(IF(period = 'A', amount, 0)), 2) AS a_total,
  ROUND(SUM(IF(period = 'B', amount, 0)), 2) AS b_total,
  ROUND(SUM(IF(period = 'A', amount, 0)) / {{A_DAYS}}, 2) AS a_per_day,
  ROUND(SUM(IF(period = 'B', amount, 0)) / {{B_DAYS}}, 2) AS b_per_day,
  ROUND(SUM(IF(period = 'B', amount, 0)) / {{B_DAYS}} - SUM(IF(period = 'A', amount, 0)) / {{A_DAYS}}, 2) AS delta_per_day,
  -- 30.4 days = an average month. This column is an estimate, not a measurement.
  ROUND((SUM(IF(period = 'B', amount, 0)) / {{B_DAYS}} - SUM(IF(period = 'A', amount, 0)) / {{A_DAYS}}) * 30.4, 0) AS delta_month_equiv_est,
  COUNT(DISTINCT IF(period = 'B', day, NULL)) AS b_days_with_cost,
  MAX(IF(period = 'B', day, NULL)) AS b_last_day_with_data,
  STRING_AGG(DISTINCT currency) AS currencies
FROM lines
GROUP BY GROUPING SETS ((bucket), ())
ORDER BY bucket IS NULL DESC,
  ABS(SUM(IF(period = 'B', amount, 0)) / {{B_DAYS}} - SUM(IF(period = 'A', amount, 0)) / {{A_DAYS}}) DESC
