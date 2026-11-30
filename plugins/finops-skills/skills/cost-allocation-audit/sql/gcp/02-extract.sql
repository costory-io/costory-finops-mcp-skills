-- Extract for scripts/allocate.py (GCP billing export, BigQuery): spend by project, folder path, service, charge class and owner keys.
-- Placeholders: {{TABLE}}, {{INVOICE_MONTH}} (YYYYMM), {{TAG_KEYS}} (quoted list with the source prefix used in check 1,
--   e.g. 'label:team', 'project_label:team', 'tag:team').
-- account_path = folder display names from project.ancestors (root first, project excluded): good input for structure rules.
-- Credits come out as separate rows (charge_class excluded:credits) so allocatable spend stays gross.
-- Export the result as CSV and run: python3 scripts/allocate.py extract.csv --keys label:team,project_label:team
WITH base AS (
  SELECT
    project.id AS account_id,
    project.name AS account_name,
    (SELECT STRING_AGG(a.display_name, '/' ORDER BY off DESC)
       FROM UNNEST(project.ancestors) AS a WITH OFFSET off WHERE off > 0) AS account_path,
    service.description AS service,
    cost,
    credits,
    CASE
      WHEN cost_type = 'tax' THEN 'excluded:tax'
      WHEN cost_type IN ('adjustment', 'rounding_error') THEN 'excluded:adjustment'
      WHEN project.id IS NULL THEN 'excluded:no_project'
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
    IFNULL((
      SELECT CONCAT('{', STRING_AGG(FORMAT('%s:%s', TO_JSON_STRING(k), TO_JSON_STRING(v)), ',' ORDER BY k), '}')
      FROM (
        SELECT CONCAT('label:', key) AS k, value AS v FROM UNNEST(labels)
        UNION ALL SELECT CONCAT('project_label:', key), value FROM UNNEST(project.labels)
        UNION ALL SELECT CONCAT('tag:', key), value FROM UNNEST(tags)
      )
      WHERE k IN ({{TAG_KEYS}}) AND TRIM(v) <> ''
    ), '{}') AS tags
  FROM `{{TABLE}}`
  WHERE invoice.month = '{{INVOICE_MONTH}}'
),
rows_out AS (
  SELECT account_id, account_name, account_path, service, charge_class, tags, cost FROM base
  UNION ALL
  SELECT b.account_id, b.account_name, b.account_path, b.service, 'excluded:credits', '{}', c.amount
  FROM base b, UNNEST(b.credits) AS c
)
SELECT IFNULL(account_id, '') AS account_id, IFNULL(account_name, '') AS account_name,
       IFNULL(account_path, '') AS account_path, '' AS resource_group,
       service, charge_class, tags, ROUND(SUM(cost), 4) AS cost
FROM rows_out
GROUP BY 1, 2, 3, 5, 6, 7
HAVING ABS(SUM(cost)) >= 0.01
ORDER BY cost DESC
