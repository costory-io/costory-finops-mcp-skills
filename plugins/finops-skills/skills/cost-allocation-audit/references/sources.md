# Sources

All pages accessed 2026-11-30. Each line says what the page confirmed for this skill.

## AWS

- https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2.html : CUR 2.0 SQL table name `COST_AND_USAGE_REPORT`; table configurations (INCLUDE_RESOURCES, INCLUDE_SPLIT_COST_ALLOCATION_DATA, ...); column groups incl. resource tags and tags.
- https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-line-item.html : `line_item_line_item_type` values (Usage, DiscountedUsage, SavingsPlanCoveredUsage, SavingsPlanNegation, SavingsPlanRecurringFee, SavingsPlanUpfrontFee, RIFee, Fee, Tax, Credit, Refund, Discount, BundledDiscount, FlateRateSubscription); `line_item_unblended_cost`, `line_item_usage_account_id`, `line_item_usage_account_name`, `line_item_product_code`, `line_item_usage_type`; resource id blank for taxes, credits, discounts.
- https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-resource-tags.html : `resource_tags` is `map<string,string>`; keys appear only if enabled as cost allocation tags, and only on line items where they have a value.
- https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-tag-columns.html : `tags` column (all tag sources, activated keys only) and its prefixes `resourceTags/`, `userAttribute/`, `accountTag/`, `costCategory/`, `iamPrincipal/`.
- https://docs.aws.amazon.com/cur/latest/userguide/dataexports-migrate.html : nested map columns `resource_tags`, `cost_category`, `product`, `discount`; tag names normalized (special characters and spaces removed, conflicts keep one value); `tags` column not normalized; legacy flattened example `resource_tags_user_creator`.
- https://docs.aws.amazon.com/cur/latest/userguide/cur-ate-run.html : Athena column name normalization rules (underscore before uppercase, lowercase, non-alphanumerics to underscore).
- https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-bill.html : `bill_billing_period_start_date` (timestamp), `bill_billing_entity`, `bill_bill_type`, `bill_payer_account_id`.
- https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-savings-plan.html : `savings_plan_savings_plan_effective_cost`, `savings_plan_total_commitment_to_date`, `savings_plan_used_commitment`.
- https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-reservation.html : `reservation_effective_cost`, `reservation_unused_amortized_upfront_fee_for_billing_period`, `reservation_unused_recurring_fee`, `reservation_reservation_a_r_n`.
- https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur-dashboard.html : official `amortized_cost` formula by line item type (used verbatim in the SQL); `billing_entity` values `AWS` and `AWS Marketplace`.
- https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-focus-1-2-aws.html and https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-focus-1-2-aws-columns.html : FOCUS table `FOCUS_1_2_AWS`; columns BilledCost, EffectiveCost, ChargeCategory, ChargeClass, CommitmentDiscountStatus, SubAccountId, SubAccountName, ServiceName, PublisherName, ProviderName, BillingPeriodStart (timestamp); `Tags` is `map<string,string>`.
- https://docs.aws.amazon.com/cur/latest/userguide/split-cost-allocation-data.html : split cost allocation data for ECS, EKS, PCS, networking, S3; opt-in in Cost Management preferences plus export setting; parent line keeps its cost, rows added; `aws:eks:*` tags on new records.
- https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/activating-tags.html : user-defined tags must be activated; up to 24 hours to appear, up to 24 hours to activate; `UpdateCostAllocationTagsStatus` API.
- https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/cost-alloc-tags.html : AWS-generated vs user-defined tags, both need activation; only the management account (or standalone account) has the cost allocation tags manager.
- https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/cost-allocation-backfill.html : backfill by management account up to 12 months, replays activation status, values only where the tag was on the resource, one request per 24 hours, can also remove deactivated keys from history.
- https://aws.amazon.com/about-aws/whats-new/2024/03/aws-cost-allocation-tags-retroactive-application : backfill announcement (March 2024), found via search.
- https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/account-tags-cost-allocation.html : account tags from AWS Organizations, activated as cost allocation tags, apply to all usage of the account including refunds, credits and charges not taggable at resource level; appear in CUR 2.0 and FOCUS.
- https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/cost-allocation-tags-timeline.html : "Last updated date" and "Last used month" metadata on the cost allocation tags page.

## Google Cloud

- https://docs.cloud.google.com/billing/docs/how-to/export-data-bigquery-tables/standard-usage : table names `gcp_billing_export_v1_<BILLING_ACCOUNT_ID>` and `gcp_billing_export_resource_v1_<...>`; fields `labels`, `project.labels`, `project.ancestors` (ordered node to root), `tags` (key, value, inherited, namespace), `credits` (id, full_name, name, type, amount) and credit types, `cost_type` (regular, tax, adjustment, rounding error), `invoice.month` (YYYYMM), `cost`, `transaction_type`, `seller_name` (Marketplace); labels not retroactive; tax not tied to a project leaves `project` empty; support owned by the billing account.
- https://docs.cloud.google.com/billing/docs/how-to/export-data-bigquery-tables/focus-export : GCP FOCUS export is Preview; no `Tags` column (uses `x_Tags`, `x_Labels`, `x_ProjectLabels`); `ChargeCategory` supports Usage, Tax, Adjustment only; SubAccountId maps to project.id.
- https://docs.cloud.google.com/docs/cuds-multiprice-datamodel (via search) : spend-based CUD fee rows and FEE_UTILIZATION_OFFSET credits. Exact fee SKU naming not confirmed (marked verify).
- https://docs.cloud.google.com/kubernetes-engine/docs/how-to/cost-allocations : GKE cost allocation labels (`goog-k8s-cluster-name`, `k8s-namespace`, `k8s-workload-type`, `k8s-workload-name`, `k8s-label/<key>`), no backfill, `kube:unallocated`, `kube:system-overhead`.

## Azure

- https://learn.microsoft.com/en-us/azure/cost-management-billing/dataset-schema/cost-usage-details-focus : FOCUS export columns (1.0 and 1.2-preview): BilledCost, EffectiveCost, ChargeCategory, ChargeClass, CommitmentDiscountStatus, SubAccountId, SubAccountName, ServiceName, PublisherName, ProviderName, `Tags` as a JSON object, `x_ResourceGroupName`, `x_PublisherCategory`.
- https://learn.microsoft.com/en-us/azure/cost-management-billing/costs/enable-tag-inheritance : tag inheritance applies to usage records not resources, current month, 8 to 24 hours; resources and purchases not emitting usage at subscription scope do not inherit.
- https://learn.microsoft.com/en-us/azure/azure-resource-manager/management/tag-support : "Tag in cost report" column, resource types that do not pass tags to cost data.

## FOCUS specification

- https://raw.githubusercontent.com/FinOps-Open-Cost-and-Usage-Spec/FOCUS_Spec/v1.2/specification/columns/chargecategory.md : ChargeCategory values Usage, Purchase, Tax, Credit, Adjustment; refunds included in Usage and Purchase.
- https://focus.finops.org/docs/specification/v1-2/columns/cost-and-usage/tags/ : Tags is a JSON key-value object; provider-defined keys must be prefixed.
- https://focus.finops.org/docs/specification/v1-2/columns/cost-and-usage/effective-cost/ : EffectiveCost must be 0 on Purchase rows meant to cover future charges; Unused commitment appears as Usage with CommitmentDiscountStatus Unused.

## Resolved on 2026-11-30 (review pass)

- GCP commitment fees. https://docs.cloud.google.com/docs/cuds-multiprice-datamodel and https://docs.cloud.google.com/billing/docs/how-to/export-data-bigquery-tables/detailed-usage : under the new spend-based CUD model the fee row has the `Default` consumption model, a `subscription.instance_id` (field present since 2024-01-25) and a `FEE_UTILIZATION_OFFSET` credit; covered usage rows carry a non-Default `consumption_model`. Fee SKU names are not a stable `commitment` prefix (only legacy resource-based fees start with `Commitment v1:`), so the SQL matches the row shape.
- `user_` prefix in `resource_tags`: seen on real CUR 2.0 exports (user-defined `eks-cluster-name` arrives as `user_eks_cluster_name`, AWS-generated `aws:eks:node` as `aws_eks_node`). The `tags` column form: `resourceTags/<key>`, `accountTag/<key>`, `costCategory/<key>`, `userAttribute/<key>`, `iamPrincipal/<key>` (https://docs.aws.amazon.com/cur/latest/userguide/table-dictionary-cur2-tag-columns.html).
- Split cost allocation: https://docs.aws.amazon.com/cur/latest/userguide/split-cost-allocation-data.html states that the shared resource's own line item keeps its total usage and cost and additional line items show the allocation; the split share is in `split_line_item_split_cost` and `split_line_item_unused_cost` (https://docs.aws.amazon.com/cur/latest/userguide/split-line-item-columns.html).
- Athena partition: Data Exports writes `BILLING_PERIOD=YYYY-MM` S3 prefixes and the Athena partition column is `billing_period` (https://docs.aws.amazon.com/cur/latest/userguide/dataexports-export-delivery.html). A table built another way may name it differently (the SQL says to delete the line then). GCP export tables: partitioning not relied on, the queries filter on `invoice.month`.

## Not verified (marked "(verify)" in SKILL.md and the SQL)

- AWS support charges identified by `line_item_product_code LIKE '%Support%'` and FOCUS `ServiceName LIKE '%Support%'`.
- `PublisherName <> ProviderName` as a marketplace marker in FOCUS (Azure also has `x_PublisherCategory`, whose values were not checked).
- Share of AWS data transfer that inherits resource tags.
