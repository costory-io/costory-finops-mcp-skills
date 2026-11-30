-- Extract for scripts/allocate.py (AWS CUR 2.0, Athena): amortized spend by account, service, charge class and owner tags.
-- Placeholders: {{TABLE}}, {{MONTH}} (YYYY-MM-01), {{PERIOD}} (YYYY-MM), {{TAG_KEYS}} (quoted list of the owner keys as they appear in
-- resource_tags, e.g. 'user_team', 'user_owner'; take them from check 1, do not guess the spelling).
-- Keeping only the owner keys keeps the result small: high-cardinality keys like Name would explode the row count.
-- Download the result as CSV and run: python3 scripts/allocate.py extract.csv --keys user_team,user_owner
WITH base AS (
  SELECT
    line_item_usage_account_id AS account_id,
    line_item_usage_account_name AS account_name,
    line_item_product_code AS service,
    CASE line_item_line_item_type
      WHEN 'SavingsPlanCoveredUsage' THEN savings_plan_savings_plan_effective_cost
      WHEN 'SavingsPlanRecurringFee' THEN savings_plan_total_commitment_to_date - savings_plan_used_commitment
      WHEN 'SavingsPlanNegation' THEN 0
      WHEN 'SavingsPlanUpfrontFee' THEN 0
      WHEN 'DiscountedUsage' THEN reservation_effective_cost
      WHEN 'RIFee' THEN reservation_unused_amortized_upfront_fee_for_billing_period + reservation_unused_recurring_fee
      ELSE IF(line_item_line_item_type = 'Fee' AND COALESCE(reservation_reservation_a_r_n, '') <> '', 0, line_item_unblended_cost)
    END AS cost,
    CASE
      WHEN line_item_line_item_type = 'Tax' THEN 'excluded:tax'
      WHEN line_item_line_item_type IN ('Credit', 'Refund') THEN 'excluded:credit_refund'
      WHEN line_item_line_item_type IN ('Discount', 'BundledDiscount') THEN 'excluded:discount'
      WHEN line_item_line_item_type IN ('SavingsPlanRecurringFee', 'RIFee') THEN 'excluded:commitment_unused'
      WHEN line_item_line_item_type IN ('SavingsPlanNegation', 'SavingsPlanUpfrontFee') THEN 'excluded:commitment_purchase'
      WHEN bill_billing_entity = 'AWS Marketplace' THEN 'excluded:marketplace'
      WHEN line_item_product_code LIKE '%Support%' THEN 'excluded:support' -- (verify)
      WHEN line_item_line_item_type = 'Fee' THEN 'excluded:fee'
      ELSE 'allocatable'
    END AS charge_class,
    json_format(CAST(
      map_filter(resource_tags, (k, v) -> k IN ({{TAG_KEYS}}) AND TRIM(v) <> '')
    AS JSON)) AS tags
  FROM {{TABLE}}
  WHERE bill_billing_period_start_date = TIMESTAMP '{{MONTH}} 00:00:00'
    AND billing_period = '{{PERIOD}}'  -- Data Exports partition (YYYY-MM): bounds the scan. Delete this line if your table has no billing_period column.
)
SELECT account_id, account_name, '' AS account_path, '' AS resource_group, service, charge_class, tags,
       ROUND(SUM(cost), 4) AS cost
FROM base
GROUP BY account_id, account_name, service, charge_class, tags
HAVING ABS(SUM(cost)) >= 0.01
ORDER BY cost DESC
