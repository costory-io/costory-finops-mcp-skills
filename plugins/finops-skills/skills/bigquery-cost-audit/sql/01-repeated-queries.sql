-- Check 1: most expensive repeated queries, last 7 days.
-- Groups identical SQL run at least 20 times. Counts each multi-statement script once.
-- on_demand_usd = list-price equivalent of bytes billed, also for jobs that ran on slots.
SELECT
  LEFT(query, 150) AS query_start,
  ANY_VALUE(user_email) AS example_user,
  COUNT(*) AS runs,
  COUNTIF(cache_hit) AS cache_hits,
  ROUND(SUM(total_bytes_billed) / POW(1024, 4), 2) AS tib_billed,
  ROUND(SUM(total_bytes_billed) / POW(1024, 4) * {{OD_TIB}}, 2) AS on_demand_usd,
  ROUND(SUM(total_slot_ms) / 3.6e6, 1) AS slot_hours
FROM `{{PROJECT}}.{{REGION}}.INFORMATION_SCHEMA.JOBS_BY_PROJECT`
WHERE creation_time > TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 7 DAY)
  AND job_type = 'QUERY'
  AND state = 'DONE'
  AND parent_job_id IS NULL
GROUP BY query, query_start
HAVING COUNT(*) >= 20
ORDER BY tib_billed DESC
LIMIT 50
