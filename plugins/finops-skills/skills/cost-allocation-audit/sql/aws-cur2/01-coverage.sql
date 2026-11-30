-- Checks 1 and 2 (AWS CUR 2.0, Athena): what the bill is made of, and tag coverage BY SPEND per tag key.
-- Placeholders: {{TABLE}} (database.table of the CUR 2.0 export), {{MONTH}} (first day of the last full month, YYYY-MM-01), {{PERIOD}} (the same month, YYYY-MM).
-- Cost = amortized cost, same rules as amortized_cost in the AWS cost and usage dashboard table:
--   covered usage carries its share of the Savings Plan / RI, fees count only for the unused commitment.
-- Only tag keys ACTIVATED as cost allocation tags appear in resource_tags. A missing key may exist on resources but be inactive.
-- Output: section = 'charge_class' rows (pct = share of the month's total amortized cost)
--         section = 'tag_key' rows (pct = coverage of allocatable spend, pct_of_lines = share of allocatable line items).
WITH base AS (
  SELECT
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
      WHEN line_item_product_code LIKE '%Support%' THEN 'excluded:support' -- (verify) product codes of your support plan
      WHEN line_item_line_item_type = 'Fee' THEN 'excluded:fee'
      ELSE 'allocatable'
    END AS charge_class,
    resource_tags
  FROM {{TABLE}}
  WHERE bill_billing_period_start_date = TIMESTAMP '{{MONTH}} 00:00:00'
    AND billing_period = '{{PERIOD}}'  -- Data Exports partition (YYYY-MM): bounds the scan. Delete this line if your table has no billing_period column.
),
alloc AS (
  SELECT SUM(cost) AS total, COUNT(*) AS lines FROM base WHERE charge_class = 'allocatable'
)
SELECT 'charge_class' AS section, charge_class AS name,
       ROUND(SUM(cost), 2) AS cost,
       ROUND(100 * SUM(cost) / (SELECT SUM(cost) FROM base), 1) AS pct,
       CAST(NULL AS DOUBLE) AS pct_of_lines
FROM base
GROUP BY charge_class
UNION ALL
SELECT 'tag_key', t.tag_key,
       ROUND(SUM(b.cost), 2),
       ROUND(100 * SUM(b.cost) / MAX(a.total), 1),
       ROUND(100.0 * COUNT(*) / MAX(a.lines), 1)
FROM base b
CROSS JOIN UNNEST(b.resource_tags) AS t(tag_key, tag_value)
CROSS JOIN alloc a
WHERE b.charge_class = 'allocatable' AND TRIM(t.tag_value) <> ''
GROUP BY t.tag_key
ORDER BY section, cost DESC
