-- Check 3: compute intensity and slot estimate per workload, last 30 days, on-demand jobs only.
-- Workload = destination table, or the user for anonymous results. Refine before routing anything.
WITH jobs AS (
  SELECT
    -- plain SELECTs write to an anonymous "_..." dataset: fall back to the user
    IF(destination_table.dataset_id IS NULL OR STARTS_WITH(destination_table.dataset_id, '_'),
       user_email,
       CONCAT(destination_table.dataset_id, '.', destination_table.table_id)) AS workload,
    total_bytes_billed,
    total_slot_ms,
    TIMESTAMP_DIFF(end_time, start_time, MILLISECOND) AS duration_ms
  FROM `{{PROJECT}}.{{REGION}}.INFORMATION_SCHEMA.JOBS_BY_PROJECT`
  WHERE creation_time > TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 30 DAY)
    AND job_type = 'QUERY'
    AND state = 'DONE'
    AND statement_type != 'SCRIPT' -- script parents duplicate their children and have no reservation_id
    AND reservation_id IS NULL     -- currently billed on-demand
),
per_workload AS (
  SELECT
    workload,
    COUNT(*) AS jobs,
    SUM(total_bytes_billed) / POW(1024, 4) AS tib_billed,
    SUM(total_slot_ms) / 3.6e6 AS slot_hours,
    -- Pessimistic rounding allowance: one extra 50-slot block per running job
    SUM(total_slot_ms + 50 * duration_ms) / 3.6e6 AS slot_hours_with_overhead
  FROM jobs
  GROUP BY workload
)
SELECT
  workload,
  jobs,
  ROUND(tib_billed, 2) AS tib_billed,
  ROUND(SAFE_DIVIDE(slot_hours, tib_billed)) AS slot_hours_per_tib,
  ROUND(tib_billed * {{OD_TIB}}) AS on_demand_usd,
  ROUND(slot_hours_with_overhead * {{SLOT_STD}}) AS standard_slots_estimate_usd,
  ROUND(slot_hours_with_overhead * {{SLOT_ENT}}) AS enterprise_slots_estimate_usd
FROM per_workload
WHERE tib_billed * {{OD_TIB}} > 10
ORDER BY on_demand_usd - standard_slots_estimate_usd DESC
