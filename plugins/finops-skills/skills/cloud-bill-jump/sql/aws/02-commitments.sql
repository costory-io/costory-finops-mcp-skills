-- Step 2 (AWS CUR 2.0, Athena): Savings Plans and Reserved Instances that cover usage in A, and whether they still do in B.
-- A commitment whose covered usage drops to 0 while the same usage continues on 'Usage' lines = expiry (or exchange).
-- end_time and last_day_covered usually point to the step day.
WITH lines AS (
  SELECT
    CASE
      WHEN line_item_usage_start_date >= TIMESTAMP '{{A_START}} 00:00:00'
       AND line_item_usage_start_date <  TIMESTAMP '{{A_END}} 00:00:00' THEN 'A'
      WHEN line_item_usage_start_date >= TIMESTAMP '{{B_START}} 00:00:00'
       AND line_item_usage_start_date <  TIMESTAMP '{{B_END}} 00:00:00' THEN 'B'
    END AS period,
    CASE WHEN COALESCE(savings_plan_savings_plan_a_r_n, '') <> '' THEN 'SavingsPlan' ELSE 'Reservation' END AS kind,
    COALESCE(NULLIF(savings_plan_savings_plan_a_r_n, ''), reservation_reservation_a_r_n) AS commitment_arn,
    COALESCE(NULLIF(savings_plan_end_time, ''), reservation_end_time) AS end_time,
    line_item_line_item_type AS line_type,
    line_item_product_code AS service,
    CAST(line_item_usage_start_date AS DATE) AS day,
    line_item_usage_amount AS qty,
    CASE line_item_line_item_type
      WHEN 'SavingsPlanCoveredUsage' THEN savings_plan_savings_plan_effective_cost
      WHEN 'DiscountedUsage' THEN reservation_effective_cost
      ELSE 0
    END AS covered_effective_cost
  FROM {{TABLE}}
  WHERE billing_period BETWEEN substr('{{A_START}}', 1, 7) AND substr('{{B_END}}', 1, 7)
    AND line_item_usage_start_date >= TIMESTAMP '{{A_START}} 00:00:00'
    AND line_item_usage_start_date <  TIMESTAMP '{{B_END}} 00:00:00'
    AND (COALESCE(savings_plan_savings_plan_a_r_n, '') <> '' OR COALESCE(reservation_reservation_a_r_n, '') <> '')
)
SELECT
  kind,
  commitment_arn,
  MAX(end_time) AS end_time,
  MAX(service) AS a_service_example,
  ROUND(SUM(CASE WHEN period = 'A' AND line_type IN ('SavingsPlanCoveredUsage', 'DiscountedUsage') THEN qty ELSE 0 END) / {{A_DAYS}}, 1) AS a_covered_qty_per_day,
  ROUND(SUM(CASE WHEN period = 'B' AND line_type IN ('SavingsPlanCoveredUsage', 'DiscountedUsage') THEN qty ELSE 0 END) / {{B_DAYS}}, 1) AS b_covered_qty_per_day,
  ROUND(SUM(CASE WHEN period = 'A' THEN covered_effective_cost ELSE 0 END) / {{A_DAYS}}, 2) AS a_covered_effective_cost_per_day,
  ROUND(SUM(CASE WHEN period = 'B' THEN covered_effective_cost ELSE 0 END) / {{B_DAYS}}, 2) AS b_covered_effective_cost_per_day,
  MAX(CASE WHEN line_type IN ('SavingsPlanCoveredUsage', 'DiscountedUsage') THEN day END) AS last_day_covered,
  MIN(CASE WHEN line_type IN ('SavingsPlanCoveredUsage', 'DiscountedUsage') THEN day END) AS first_day_covered,
  ROUND(SUM(CASE WHEN period = 'A' THEN covered_effective_cost ELSE 0 END) / {{A_DAYS}}
      - SUM(CASE WHEN period = 'B' THEN covered_effective_cost ELSE 0 END) / {{B_DAYS}}, 2) AS covered_cost_lost_per_day
FROM lines
WHERE period IS NOT NULL
GROUP BY kind, commitment_arn
ORDER BY covered_cost_lost_per_day DESC
