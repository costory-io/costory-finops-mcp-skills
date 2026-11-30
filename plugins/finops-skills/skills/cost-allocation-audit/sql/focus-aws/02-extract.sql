-- Extract for scripts/allocate.py from a FOCUS 1.2 export (AWS Data Exports, Athena).
-- Placeholders: {{TABLE}}, {{MONTH}} (YYYY-MM-01), {{PERIOD}} (YYYY-MM), {{TAG_KEYS}} (quoted owner keys exactly as check 1 shows them).
WITH base AS (
  SELECT
    SubAccountId AS account_id,
    SubAccountName AS account_name,
    ServiceName AS service,
    EffectiveCost AS cost,
    CASE
      WHEN ChargeCategory = 'Tax' THEN 'excluded:tax'
      WHEN ChargeCategory = 'Credit' THEN 'excluded:credit'
      WHEN ChargeCategory = 'Adjustment' THEN 'excluded:adjustment'
      WHEN ChargeClass = 'Correction' THEN 'excluded:correction'
      WHEN ChargeCategory = 'Purchase' THEN 'excluded:purchase'
      WHEN CommitmentDiscountStatus = 'Unused' THEN 'excluded:commitment_unused'
      WHEN PublisherName <> ProviderName THEN 'excluded:marketplace' -- (verify)
      WHEN ServiceName LIKE '%Support%' THEN 'excluded:support' -- (verify)
      ELSE 'allocatable'
    END AS charge_class,
    json_format(CAST(map_filter(Tags, (k, v) -> k IN ({{TAG_KEYS}}) AND TRIM(v) <> '') AS JSON)) AS tags
  FROM {{TABLE}}
  WHERE BillingPeriodStart = TIMESTAMP '{{MONTH}} 00:00:00'
    AND billing_period = '{{PERIOD}}'  -- Data Exports partition (YYYY-MM): bounds the scan. Delete this line if your table has no billing_period column.
)
SELECT COALESCE(account_id, '') AS account_id, COALESCE(account_name, '') AS account_name,
       '' AS account_path, '' AS resource_group, service, charge_class, tags,
       ROUND(SUM(cost), 4) AS cost
FROM base
GROUP BY account_id, account_name, service, charge_class, tags
HAVING ABS(SUM(cost)) >= 0.01
ORDER BY cost DESC
