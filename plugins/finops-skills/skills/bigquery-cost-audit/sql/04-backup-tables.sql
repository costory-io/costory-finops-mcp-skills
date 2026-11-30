-- Check 4: tables that look like forgotten backups or temp copies.
-- Candidates for review only. Date suffixes are excluded on purpose (GA4 and exports shard by date).
-- usd_month_logical uses logical rates: a comparison, not the saving, on physical-billed datasets.
SELECT
  table_schema AS dataset,
  table_name,
  DATE(creation_time) AS created,
  DATE(storage_last_modified_time) AS last_modified,
  ROUND(total_logical_bytes / POW(1024, 3), 1) AS logical_gib,
  ROUND((active_logical_bytes * {{LOG_ACTIVE}} + long_term_logical_bytes * {{LOG_LT}})
        / POW(1024, 3), 2) AS usd_month_logical
FROM `{{PROJECT}}.{{REGION}}.INFORMATION_SCHEMA.TABLE_STORAGE`
WHERE NOT deleted
  AND NOT STARTS_WITH(table_schema, '_') -- anonymous result and script datasets
  AND REGEXP_CONTAINS(LOWER(table_name),
        r'(backup|bkp|_bak$|_old$|_copy|_save|^tmp_|_tmp$|^temp_)')
ORDER BY total_logical_bytes DESC
