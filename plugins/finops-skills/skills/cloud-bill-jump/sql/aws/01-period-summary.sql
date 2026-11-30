-- Step 1 and 2 (AWS CUR 2.0, Athena): calendar-normalized totals per period, split by charge type.
-- Periods are [start, end) in UTC. A is the baseline, B the period that "went up". They must not overlap.
-- The COST placeholder is the cost expression (amortized by default, see scripts/run_check.sh).
-- If your table has no billing_period partition column, delete that line of the WHERE clause.
WITH lines AS (
  SELECT
    CASE
      WHEN line_item_usage_start_date >= TIMESTAMP '{{A_START}} 00:00:00'
       AND line_item_usage_start_date <  TIMESTAMP '{{A_END}} 00:00:00' THEN 'A'
      WHEN line_item_usage_start_date >= TIMESTAMP '{{B_START}} 00:00:00'
       AND line_item_usage_start_date <  TIMESTAMP '{{B_END}} 00:00:00' THEN 'B'
    END AS period,
    CASE
      WHEN line_item_line_item_type IN ('Usage', 'DiscountedUsage', 'SavingsPlanCoveredUsage', 'SavingsPlanNegation') THEN 'usage'
      WHEN line_item_line_item_type IN ('Fee', 'SavingsPlanUpfrontFee') THEN 'upfront_fees'
      WHEN line_item_line_item_type IN ('RIFee', 'SavingsPlanRecurringFee') THEN 'commitment_recurring'
      WHEN line_item_line_item_type IN ('Credit', 'Refund') THEN 'credits_refunds'
      WHEN line_item_line_item_type IN ('Discount', 'BundledDiscount') THEN 'discounts'
      WHEN line_item_line_item_type = 'Tax' THEN 'tax'
      ELSE 'other'
    END AS bucket,
    line_item_line_item_type AS line_type,
    line_item_currency_code AS currency,
    CAST(line_item_usage_start_date AS DATE) AS day,
    {{COST}} AS cost
  FROM {{TABLE}}
  WHERE billing_period BETWEEN substr('{{A_START}}', 1, 7) AND substr('{{B_END}}', 1, 7)
    AND line_item_usage_start_date >= TIMESTAMP '{{A_START}} 00:00:00'
    AND line_item_usage_start_date <  TIMESTAMP '{{B_END}} 00:00:00'
)
SELECT
  COALESCE(bucket, 'TOTAL') AS charge_bucket,
  COALESCE(line_type, '') AS charge_type,
  ROUND(SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END), 2) AS a_total,
  ROUND(SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END), 2) AS b_total,
  ROUND(SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}}, 2) AS a_per_day,
  ROUND(SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}}, 2) AS b_per_day,
  ROUND(SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}}
      - SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}}, 2) AS delta_per_day,
  -- 30.4 days = an average month. This column is an estimate, not a measurement.
  ROUND((SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}}
       - SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}}) * 30.4, 0) AS delta_month_equiv_est,
  COUNT(DISTINCT CASE WHEN period = 'B' THEN day END) AS b_days_with_cost,
  MAX(CASE WHEN period = 'B' THEN day END) AS b_last_day_with_data,
  COUNT(DISTINCT currency) AS n_currencies
FROM lines
WHERE period IS NOT NULL
GROUP BY GROUPING SETS ((bucket, line_type), ())
ORDER BY bucket IS NULL DESC, ABS(SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}}
                                - SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}}) DESC
