-- Checks 1 and 2 on a FOCUS 1.2 export from AWS Data Exports (table FOCUS_1_2_AWS, queried in Athena).
-- Placeholders: {{TABLE}}, {{MONTH}} (YYYY-MM-01 of the last full month), {{PERIOD}} (the same month, YYYY-MM).
-- Cost = EffectiveCost (amortized). The FOCUS spec sets EffectiveCost to 0 on Purchase rows that cover future charges,
-- so commitment purchases do not double count; the unused part of a commitment shows as CommitmentDiscountStatus = 'Unused'.
-- Refunds are negative rows INSIDE Usage and Purchase in FOCUS, not a separate category.
-- For Azure FOCUS exports (Tags is a JSON object in a CSV), use scripts/allocate.py --focus instead of SQL.
WITH base AS (
  SELECT
    EffectiveCost AS cost,
    CASE
      WHEN ChargeCategory = 'Tax' THEN 'excluded:tax'
      WHEN ChargeCategory = 'Credit' THEN 'excluded:credit'
      WHEN ChargeCategory = 'Adjustment' THEN 'excluded:adjustment'
      WHEN ChargeClass = 'Correction' THEN 'excluded:correction'
      WHEN ChargeCategory = 'Purchase' THEN 'excluded:purchase'
      WHEN CommitmentDiscountStatus = 'Unused' THEN 'excluded:commitment_unused'
      WHEN PublisherName <> ProviderName THEN 'excluded:marketplace' -- (verify) heuristic for third-party charges
      WHEN ServiceName LIKE '%Support%' THEN 'excluded:support' -- (verify)
      ELSE 'allocatable'
    END AS charge_class,
    Tags
  FROM {{TABLE}}
  WHERE BillingPeriodStart = TIMESTAMP '{{MONTH}} 00:00:00'
    AND billing_period = '{{PERIOD}}'  -- Data Exports partition (YYYY-MM): bounds the scan. Delete this line if your table has no billing_period column.
),
alloc AS (
  SELECT SUM(cost) AS total, COUNT(*) AS lines FROM base WHERE charge_class = 'allocatable'
)
SELECT 'charge_class' AS section, charge_class AS name, ROUND(SUM(cost), 2) AS cost,
       ROUND(100 * SUM(cost) / (SELECT SUM(cost) FROM base), 1) AS pct,
       CAST(NULL AS DOUBLE) AS pct_of_lines
FROM base GROUP BY charge_class
UNION ALL
SELECT 'tag_key', t.tag_key, ROUND(SUM(b.cost), 2),
       ROUND(100 * SUM(b.cost) / MAX(a.total), 1),
       ROUND(100.0 * COUNT(*) / MAX(a.lines), 1)
FROM base b
CROSS JOIN UNNEST(b.Tags) AS t(tag_key, tag_value)
CROSS JOIN alloc a
WHERE b.charge_class = 'allocatable' AND TRIM(t.tag_value) <> ''
GROUP BY t.tag_key
ORDER BY section, cost DESC
