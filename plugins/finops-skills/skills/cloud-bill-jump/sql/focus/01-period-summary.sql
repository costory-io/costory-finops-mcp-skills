-- Step 1 and 2 (FOCUS 1.x export, Athena or BigQuery): calendar-normalized totals per period,
-- split by ChargeCategory (Usage, Purchase, Tax, Credit, Adjustment) and ChargeFrequency (One-Time, Recurring, Usage-Based).
-- Portable SQL (CASE, CAST, GROUPING SETS) so the same file runs on the AWS FOCUS export in Athena and on a FOCUS
-- view in BigQuery. The COST placeholder defaults to EffectiveCost (amortized; Purchase rows that cover usage are 0 there).
WITH lines AS (
  SELECT
    CASE
      WHEN ChargePeriodStart >= TIMESTAMP '{{A_START}} 00:00:00' AND ChargePeriodStart < TIMESTAMP '{{A_END}} 00:00:00' THEN 'A'
      WHEN ChargePeriodStart >= TIMESTAMP '{{B_START}} 00:00:00' AND ChargePeriodStart < TIMESTAMP '{{B_END}} 00:00:00' THEN 'B'
    END AS period,
    ChargeCategory AS charge_category,
    ChargeFrequency AS charge_frequency,
    ChargeClass AS charge_class,
    CAST(ChargePeriodStart AS DATE) AS day,
    {{COST}} AS cost
  FROM {{TABLE}}
  WHERE ChargePeriodStart >= TIMESTAMP '{{A_START}} 00:00:00'
    AND ChargePeriodStart <  TIMESTAMP '{{B_END}} 00:00:00'
)
SELECT
  COALESCE(charge_category, 'TOTAL') AS category,
  COALESCE(charge_frequency, '') AS frequency,
  COALESCE(charge_class, '') AS class,
  ROUND(SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END), 2) AS a_total,
  ROUND(SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END), 2) AS b_total,
  ROUND(SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}}, 2) AS a_per_day,
  ROUND(SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}}, 2) AS b_per_day,
  ROUND(SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}}
      - SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}}, 2) AS delta_per_day,
  -- 30.4 days = an average month. This column is an estimate, not a measurement.
  ROUND((SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}}
       - SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}}) * 30.4, 0) AS delta_month_equiv_est,
  MAX(CASE WHEN period = 'B' THEN day END) AS b_last_day_with_data
FROM lines
WHERE period IS NOT NULL
GROUP BY GROUPING SETS ((charge_category, charge_frequency, charge_class), ())
ORDER BY charge_category IS NULL DESC,
  ABS(SUM(CASE WHEN period = 'B' THEN cost ELSE 0 END) / {{B_DAYS}}
    - SUM(CASE WHEN period = 'A' THEN cost ELSE 0 END) / {{A_DAYS}}) DESC
