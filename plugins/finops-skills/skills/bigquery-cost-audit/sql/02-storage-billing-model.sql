-- Check 2: logical vs physical storage forecast per dataset, with the current billing model.
-- active_physical_bytes already includes time-travel bytes: subtract them to avoid double counting.
-- Deleted tables add no logical charge but their retained physical history still counts.
WITH t AS (
  SELECT
    table_schema AS dataset,
    IF(NOT deleted, active_logical_bytes, 0) / POW(1024, 3) AS active_logical_gib,
    IF(NOT deleted, long_term_logical_bytes, 0) / POW(1024, 3) AS long_term_logical_gib,
    (active_physical_bytes - time_travel_physical_bytes) / POW(1024, 3) AS active_physical_gib,
    long_term_physical_bytes / POW(1024, 3) AS long_term_physical_gib,
    (time_travel_physical_bytes + fail_safe_physical_bytes) / POW(1024, 3) AS history_gib
  FROM `{{PROJECT}}.{{REGION}}.INFORMATION_SCHEMA.TABLE_STORAGE`
  WHERE table_type = 'BASE TABLE'
    AND NOT STARTS_WITH(table_schema, '_') -- anonymous result and script datasets
),
model AS (
  SELECT schema_name AS dataset, UPPER(TRIM(option_value, '"')) AS current_model
  FROM `{{PROJECT}}.{{REGION}}.INFORMATION_SCHEMA.SCHEMATA_OPTIONS`
  WHERE option_name = 'storage_billing_model'
)
SELECT
  t.dataset,
  COALESCE(ANY_VALUE(model.current_model), 'LOGICAL') AS current_model,
  ROUND(SUM(active_logical_gib * {{LOG_ACTIVE}} + long_term_logical_gib * {{LOG_LT}})) AS logical_usd_month,
  ROUND(SUM(active_physical_gib * {{PHYS_ACTIVE}} + long_term_physical_gib * {{PHYS_LT}}
            + history_gib * {{PHYS_ACTIVE}})) AS physical_usd_month,
  ROUND(SAFE_DIVIDE(SUM(active_logical_gib + long_term_logical_gib),
                    SUM(active_physical_gib + long_term_physical_gib)), 1) AS compression_ratio,
  ROUND(SAFE_DIVIDE(SUM(history_gib), SUM(active_physical_gib)), 2) AS churn_ratio
FROM t
LEFT JOIN model USING (dataset)
GROUP BY t.dataset
ORDER BY logical_usd_month - physical_usd_month DESC
