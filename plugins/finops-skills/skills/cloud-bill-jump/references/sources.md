# Sources

All pages accessed 2026-11-30. Column names and behaviors in SKILL.md and sql/ were checked against these pages; anything not confirmed here is marked "(verify)" where it is used.

## AWS

| URL | What it confirmed |
|-----|-------------------|
| https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-line-item.html | CUR 2.0 line item columns: `line_item_line_item_type` and its values (`Usage`, `DiscountedUsage`, `SavingsPlanCoveredUsage`, `SavingsPlanNegation`, `SavingsPlanUpfrontFee`, `SavingsPlanRecurringFee`, `Fee`, `RIFee`, `Credit`, `Refund`, `Discount`, `BundledDiscount`, `Tax`, `FlateRateSubscription`); `line_item_unblended_cost`, `line_item_net_unblended_cost` (only when the account has a discount in the period), `line_item_usage_start_date` (UTC), `line_item_usage_amount`, `line_item_usage_type`, `line_item_product_code`, `line_item_usage_account_id`, `line_item_currency_code`; `line_item_resource_id` added by INCLUDE_RESOURCES; credits and refunds can be applied after the bill is finalized; `UnblendedRate` is 0 on RI `DiscountedUsage` lines. |
| https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2.html | CUR 2.0 fixed schema, table configurations (TIME_GRANULARITY, INCLUDE_RESOURCES, ...), member accounts only appear from the date they joined the organization. |
| https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-savings-plan.html | `savings_plan_savings_plan_a_r_n`, `savings_plan_end_time` (string), `savings_plan_savings_plan_effective_cost`, `savings_plan_net_savings_plan_effective_cost`, `savings_plan_total_commitment_to_date`, `savings_plan_used_commitment`, amortized upfront and recurring commitment columns. |
| https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-reservation.html | `reservation_reservation_a_r_n`, `reservation_end_time` (string), `reservation_effective_cost`, `reservation_net_effective_cost`, `reservation_unused_amortized_upfront_fee_for_billing_period`, `reservation_unused_recurring_fee` and their `net_` variants. |
| https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-bill.html | `bill_bill_type` values (Anniversary, Purchase, Refund), `bill_billing_period_start_date`. No `billing_period` column in the dictionary (it is the Athena partition, see below). |
| https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-product.html | `product` is a map column; `product_sku`, `product_servicecode`, `product_instance_type`, etc. |
| https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-resource-tags.html | `resource_tags` map column; keys appear only once activated as cost allocation tags. |
| https://docs.aws.amazon.com/cur/latest/userguide/dataexports-export-delivery.html | CUR 2.0 refreshed at least once a day; previous billing period may be updated during the first two weeks after it ends; S3 partition `BILLING_PERIOD=YYYY-MM`; Athena partition column `billing_period`. |
| https://docs.aws.amazon.com/cur/latest/userguide/dataexports-processing.html | Athena setup through a Glue crawler on the export `data/` folder. |
| https://docs.aws.amazon.com/cur/latest/userguide/cur-sp.html | `SavingsPlanCoveredUsage` carries the on-demand unblended cost, offset by `SavingsPlanNegation` (negative usage amount in AWS's example); `SavingsPlanRecurringFee` hourly; for All Upfront it shows the unused portion; `SavingsPlanEffectiveCost` on covered lines. |
| https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-focus-1-2-aws.html | AWS FOCUS 1.2 export table name `FOCUS_1_2_AWS`, extra columns `x_Discounts`, `x_Operation`, `x_ServiceCode`. |
| https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/activating-tags.html | Tag keys take up to 24 hours to appear and up to 24 hours to activate. |
| https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/cost-allocation-backfill.html | Management account can backfill cost allocation tags for up to 12 months; updates Cost Explorer, Data Exports and CUR. |
| https://docs.aws.amazon.com/cost-management/latest/userguide/ce-what-is.html | Cost Explorer: 13 months of history by default, refresh at least every 24 hours, API $0.01 per paginated request. |
| https://docs.aws.amazon.com/cost-management/latest/userguide/ce-cost-comparison.html | Cost Comparison compares two selected months and breaks down drivers including usage and discount changes. |
| https://docs.aws.amazon.com/aws-cost-management/latest/APIReference/API_GetCostAndUsage.html | Metrics (`AmortizedCost`, `NetAmortizedCost`, `UnblendedCost`, `UsageQuantity`, ...), granularity DAILY/MONTHLY/HOURLY, up to two GroupBy, `UsageQuantity` mixes units unless filtered by usage type. |

## GCP

| URL | What it confirmed |
|-----|-------------------|
| https://docs.cloud.google.com/billing/docs/how-to/export-data-bigquery-tables/detailed-usage | Detailed table `gcp_billing_export_resource_v1_<BILLING_ACCOUNT_ID>`; `cost`, `cost_type` (`regular`, `tax`, `adjustment`, `rounding_error`), `credits` (`name`, `amount`, `full_name`, `id`, `type`) and credit type values, `usage_start_time`, `export_time`, `invoice.month`, `sku.id`, `sku.description`, `service.description`, `project.id`, `resource.name`, `resource.global_name`, `usage.amount_in_pricing_units`, `usage.pricing_unit`, `price.effective_price`, `cost_at_list`, `currency`, `currency_conversion_rate` (divide cost by it for USD), `labels`, `adjustment_info`; data typically within a day, sometimes longer; corrections appended as negating rows; late usage can roll into the next invoice month; labels only from the date applied. |
| https://docs.cloud.google.com/billing/docs/how-to/export-data-bigquery-tables/standard-usage | Standard table `gcp_billing_export_v1_<BILLING_ACCOUNT_ID>` has no resource-level fields; official net-of-credits query `SUM(cost) + SUM(IFNULL((SELECT SUM(c.amount) FROM UNNEST(credits) c), 0))`. |
| https://docs.cloud.google.com/billing/docs/how-to/bq-examples | Official examples filter detailed export on `_PARTITIONTIME`; credit-type filtering pattern. Partitioning scheme itself not stated, hence the lower-bound-only filter. |

## FOCUS

| URL | What it confirmed |
|-----|-------------------|
| https://focus.finops.org/focus-specification/v1-2/ | FOCUS 1.2 column list (Billed Cost, Effective Cost, List Cost, Charge Category, Charge Class, Charge Frequency, Charge Period Start, Service Name, SKU ID, Pricing Quantity, Pricing Unit, Resource ID, Sub Account ID, Billing Currency, Commitment Discount ID, Tags). |
| https://focus.finops.org/docs/specification/v1-4/columns/cost-and-usage/charge-category/ | `ChargeCategory` values: Usage, Purchase, Tax, Credit, Adjustment. |
| https://focus.finops.org/docs/specification/v1-4/columns/cost-and-usage/charge-frequency/ | `ChargeFrequency` values: One-Time, Recurring, Usage-Based. |
| https://focus.finops.org/docs/specification/v1-4/columns/cost-and-usage/effective-cost/ | `EffectiveCost` includes amortized purchases on usage rows; it is 0 on Purchase rows that cover eligible charges. |

## Resolved on 2026-11-30 (review pass)

- https://docs.aws.amazon.com/cost-management/latest/userguide/ce-configuring-data.html and ce-resource-daily.html : Cost Explorer 14 months daily by default, up to 38 months monthly (multi-year opt-in), resource-level data at daily granularity for the past 14 days, opt-in from the management account.
- https://docs.aws.amazon.com/cur/latest/userguide/troubleshooting-cur.html : CUR backfill through a support case, with the account creation and organization change exclusions; no maximum stated.
- https://docs.cloud.google.com/billing/docs/how-to/export-data-bigquery : multi-region datasets get data from the start of the previous month, regional datasets from the enable date.
- https://cloud.google.com/billing/docs/how-to/export-data-bigquery-tables/standard-usage : invoice-month example queries truncate `usage_start_time` in `US/Pacific`.

- https://docs.cloud.google.com/docs/cuds-multiprice-datamodel : new spend-based CUD model; fee rows carry `subscription.instance_id`, the `Default` consumption model and a `FEE_UTILIZATION_OFFSET` credit whose shortfall is the unused commitment; legacy resource-based fee SKUs start with `Commitment v1:`.

## Not verified (marked "(verify)" where used)

- The CUR amortized and net amortized cost expressions in `scripts/run_check.sh` follow the community pattern used by AWS Well-Architected CUR queries; the official query library page was not reachable. Reconcile one month against Cost Explorer amortized cost.
- `SavingsPlanRecurringFee` has no per-line net column; the net amortized preset reuses the non-net unused-commitment formula.
- How AWS Support plans and annual Marketplace subscriptions appear in CUR 2.0 (product code, line type).
- GCP Billing Reports option names.
- Maximum AWS CUR backfill depth (not documented by AWS; third parties report 36 months).
- FOCUS column IDs are given in PascalCase per the spec convention (`ChargePeriodStart`, `PricingQuantity`, `SkuId`); exact casing in a given provider's table may differ.
