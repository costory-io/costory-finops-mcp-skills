-- Checks 1 and 2 (GCP billing export, BigQuery): what the bill is made of, and label/tag coverage BY SPEND per key.
-- Placeholders: {{TABLE}} (project.dataset.gcp_billing_export_v1_XXXX or gcp_billing_export_resource_v1_XXXX),
--               {{INVOICE_MONTH}} (YYYYMM of the last full month).
-- Cost = `cost` before credits. Credits (CUD, SUD, promotions, free tier, discounts) are reported as their own class.
-- Three ownership sources, reported separately: label:<key> (resource labels), project_label:<key>, tag:<key> (resource manager tags).
-- Output: section = 'charge_class' rows (pct = share of gross cost) and 'tag_key' rows (pct = coverage of allocatable spend).
WITH base AS (
  SELECT
    cost,
    CASE
      WHEN cost_type = 'tax' THEN 'excluded:tax'
      WHEN cost_type IN ('adjustment', 'rounding_error') THEN 'excluded:adjustment'
      WHEN project.id IS NULL THEN 'excluded:no_project' -- billing-account level: support, some taxes
      WHEN seller_name IS NOT NULL THEN 'excluded:marketplace'
      -- Commitment fee rows: legacy resource-based fees have SKUs starting 'Commitment v1:'; under the new
      -- spend-based model the fee SKU name varies, so match the row shape instead: a subscription id, the Default
      -- consumption model, and no CUD credit (covered usage carries a non-Default model or a CUD credit).
      WHEN LOWER(sku.description) LIKE 'commitment v1:%'
        OR (subscription.instance_id IS NOT NULL
            AND IFNULL(consumption_model.description, 'Default') = 'Default'
            AND NOT EXISTS (SELECT 1 FROM UNNEST(credits) c
                            WHERE c.type IN ('COMMITTED_USAGE_DISCOUNT', 'COMMITTED_USAGE_DISCOUNT_DOLLAR_BASE')))
        THEN 'excluded:commitment_fee'
      ELSE 'allocatable'
    END AS charge_class,
    labels,
    project.labels AS project_labels,
    tags
  FROM `{{TABLE}}`
  WHERE invoice.month = '{{INVOICE_MONTH}}'
  -- Add a filter on the table's partition column to bound the scan (verify which one your export table uses).
),
credits AS (
  SELECT SUM(c.amount) AS cost
  FROM `{{TABLE}}`, UNNEST(credits) AS c
  WHERE invoice.month = '{{INVOICE_MONTH}}'
),
alloc AS (
  SELECT SUM(cost) AS total, COUNT(*) AS lines FROM base WHERE charge_class = 'allocatable'
),
keyed AS (
  SELECT b.cost, CONCAT('label:', l.key) AS k
  FROM base b, UNNEST(b.labels) AS l
  WHERE b.charge_class = 'allocatable' AND TRIM(l.value) <> ''
  UNION ALL
  SELECT b.cost, CONCAT('project_label:', l.key)
  FROM base b, UNNEST(b.project_labels) AS l
  WHERE b.charge_class = 'allocatable' AND TRIM(l.value) <> ''
  UNION ALL
  SELECT b.cost, CONCAT('tag:', t.key)
  FROM base b, UNNEST(b.tags) AS t
  WHERE b.charge_class = 'allocatable' AND TRIM(t.value) <> ''
)
SELECT 'charge_class' AS section, charge_class AS name, ROUND(SUM(cost), 2) AS cost,
       ROUND(100 * SUM(cost) / (SELECT SUM(cost) FROM base), 1) AS pct,
       CAST(NULL AS FLOAT64) AS pct_of_lines
FROM base GROUP BY charge_class
UNION ALL
SELECT 'charge_class', 'excluded:credits', ROUND(cost, 2),
       ROUND(100 * cost / (SELECT SUM(cost) FROM base), 1), NULL
FROM credits
UNION ALL
SELECT 'tag_key', k, ROUND(SUM(cost), 2),
       ROUND(100 * SUM(cost) / ANY_VALUE(a.total), 1),
       ROUND(100 * COUNT(*) / ANY_VALUE(a.lines), 1)
FROM keyed CROSS JOIN alloc AS a
GROUP BY k
ORDER BY section, cost DESC
