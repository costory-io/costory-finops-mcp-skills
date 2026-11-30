-- Step 2 (GCP billing export, BigQuery): every credit (CUD, sustained use, promotion, discount...) per period,
-- with first and last day seen. Credits are negative amounts: a credit that shrinks toward 0 makes the net bill go up
-- with flat usage. last_day_seen inside the window = the credit stopped (CUD term ended, promotion exhausted or expired).
WITH base AS (
  SELECT
    CASE
      WHEN usage_start_time >= TIMESTAMP '{{A_START}} 00:00:00' AND usage_start_time < TIMESTAMP '{{A_END}} 00:00:00' THEN 'A'
      WHEN usage_start_time >= TIMESTAMP '{{B_START}} 00:00:00' AND usage_start_time < TIMESTAMP '{{B_END}} 00:00:00' THEN 'B'
    END AS period,
    DATE(usage_start_time) AS day,
    service.description AS service,
    c.type AS credit_type,
    c.name AS credit_name,
    c.amount AS amount
  FROM {{TABLE}}, UNNEST(credits) AS c
  WHERE DATE(_PARTITIONTIME) >= DATE '{{A_START}}'
    AND usage_start_time >= TIMESTAMP '{{A_START}} 00:00:00'
    AND usage_start_time <  TIMESTAMP '{{B_END}} 00:00:00'
)
SELECT
  credit_type,
  credit_name,
  ANY_VALUE(service) AS service_example,
  ROUND(SUM(IF(period = 'A', amount, 0)) / {{A_DAYS}}, 2) AS a_per_day,
  ROUND(SUM(IF(period = 'B', amount, 0)) / {{B_DAYS}}, 2) AS b_per_day,
  ROUND(SUM(IF(period = 'B', amount, 0)) / {{B_DAYS}} - SUM(IF(period = 'A', amount, 0)) / {{A_DAYS}}, 2) AS net_cost_delta_per_day,
  MIN(day) AS first_day_seen,
  MAX(day) AS last_day_seen
FROM base
WHERE period IS NOT NULL
GROUP BY credit_type, credit_name
ORDER BY ABS(SUM(IF(period = 'B', amount, 0)) / {{B_DAYS}} - SUM(IF(period = 'A', amount, 0)) / {{A_DAYS}}) DESC
