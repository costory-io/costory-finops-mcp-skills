#!/usr/bin/env bash
# Run one read-only check of the bill-jump method against a billing export, and print CSV.
#
# Usage: run_check.sh <aws|gcp|focus-athena|focus-bq> <01..05> <table> <A_START> <A_END> <B_START> <B_END>
#   Periods are [start, end) dates, YYYY-MM-DD, UTC. A = baseline, B = the period that went up. No overlap.
#   table: as your engine expects it, e.g. cur_db.cur2  or  my-proj.billing.gcp_billing_export_resource_v1_XXXX
#
# Environment (all optional):
#   COST       cost preset or a raw SQL expression.
#              aws:   amortized (default) | unblended | net_unblended | net_amortized
#              gcp:   net (default, cost + credits) | gross (cost only) | list (cost_at_list)
#              focus: effective (default, EffectiveCost) | billed (BilledCost) | list (ListCost)
#   SERVICE    LIKE pattern for checks 04-05 (AWS product code, GCP service.description, e.g. 'AmazonEC2'). Default '%'.
#   DETAIL     LIKE pattern for checks 04-05 (AWS usage type, GCP SKU description, e.g. '%BoxUsage%'). Default '%'.
#   Athena:    ATHENA_WORKGROUP (default primary), ATHENA_OUTPUT (s3://... if the workgroup has none), AWS_PROFILE, AWS_REGION
#   DRY_RUN=1  print the filled SQL and stop (to paste it into the Athena or BigQuery console yourself)
#   BigQuery:  BILLING_PROJECT (project that runs and pays for the query), MAX_BYTES (default 100 GB cap)
#
# Only SELECT statements are sent. Athena writes the result CSV to its query-results location, as every Athena query does.
set -euo pipefail
shopt -u patsub_replacement 2>/dev/null || true # bash >= 5.2 would treat '&' in replacements specially

engine="${1:?engine: aws|gcp|focus-athena|focus-bq}"
check="${2:?check number 01-05}"
table="${3:?table name}"
a_start="${4:?A_START YYYY-MM-DD}"; a_end="${5:?A_END}"; b_start="${6:?B_START}"; b_end="${7:?B_END}"

dir="$(cd "$(dirname "$0")/.." && pwd)"
case "$engine" in
  aws) sub=aws; runner=athena ;;
  gcp) sub=gcp; runner=bq ;;
  focus-athena) sub=focus; runner=athena ;;
  focus-bq) sub=focus; runner=bq ;;
  *) echo "Unknown engine '$engine'" >&2; exit 1 ;;
esac
sql_file="$(ls "$dir"/sql/"$sub"/"$check"-*.sql 2>/dev/null | head -1)"
[ -n "$sql_file" ] || { echo "No check $check for $sub (FOCUS has 01 and 03 only)" >&2; exit 1; }

# Day counts, computed here so the SQL stays portable between Athena and BigQuery.
to_epoch() { date -u -d "$1" +%s 2>/dev/null || date -u -j -f %Y-%m-%d "$1" +%s; }
a_days=$(( ( $(to_epoch "$a_end") - $(to_epoch "$a_start") ) / 86400 ))
b_days=$(( ( $(to_epoch "$b_end") - $(to_epoch "$b_start") ) / 86400 ))
[ "$a_days" -gt 0 ] && [ "$b_days" -gt 0 ] || { echo "Each period needs end > start" >&2; exit 1; }
[[ "$a_end" > "$b_start" ]] && { echo "Periods overlap: A must end on or before B starts" >&2; exit 1; }

aws_amortized="CASE line_item_line_item_type
  WHEN 'SavingsPlanCoveredUsage' THEN savings_plan_savings_plan_effective_cost
  WHEN 'SavingsPlanRecurringFee' THEN savings_plan_total_commitment_to_date - savings_plan_used_commitment
  WHEN 'SavingsPlanNegation' THEN 0
  WHEN 'SavingsPlanUpfrontFee' THEN 0
  WHEN 'DiscountedUsage' THEN reservation_effective_cost
  WHEN 'RIFee' THEN reservation_unused_amortized_upfront_fee_for_billing_period + reservation_unused_recurring_fee
  WHEN 'Fee' THEN CASE WHEN COALESCE(reservation_reservation_a_r_n, '') <> '' THEN 0 ELSE line_item_unblended_cost END
  ELSE line_item_unblended_cost END"
# net_* columns exist only when the account had a discount in the billing period (see references/sources.md).
aws_net_amortized="CASE line_item_line_item_type
  WHEN 'SavingsPlanCoveredUsage' THEN savings_plan_net_savings_plan_effective_cost
  WHEN 'SavingsPlanRecurringFee' THEN savings_plan_total_commitment_to_date - savings_plan_used_commitment
  WHEN 'SavingsPlanNegation' THEN 0
  WHEN 'SavingsPlanUpfrontFee' THEN 0
  WHEN 'DiscountedUsage' THEN reservation_net_effective_cost
  WHEN 'RIFee' THEN reservation_net_unused_amortized_upfront_fee_for_billing_period + reservation_net_unused_recurring_fee
  WHEN 'Fee' THEN CASE WHEN COALESCE(reservation_reservation_a_r_n, '') <> '' THEN 0 ELSE line_item_net_unblended_cost END
  ELSE line_item_net_unblended_cost END"

cost="${COST:-}"
case "$sub:$cost" in
  aws:|aws:amortized) cost="$aws_amortized" ;;
  aws:unblended) cost="line_item_unblended_cost" ;;
  aws:net_unblended) cost="line_item_net_unblended_cost" ;;
  aws:net_amortized) cost="$aws_net_amortized" ;;
  gcp:|gcp:net) cost="cost + IFNULL((SELECT SUM(c.amount) FROM UNNEST(credits) c), 0)" ;;
  gcp:gross) cost="cost" ;;
  gcp:list) cost="cost_at_list" ;;
  focus:|focus:effective) cost="EffectiveCost" ;;
  focus:billed) cost="BilledCost" ;;
  focus:list) cost="ListCost" ;;
  *) ;; # raw SQL expression supplied by the user
esac

sql="$(cat "$sql_file")"
fill() { local pat="{{$1}}"; sql="${sql//"$pat"/$2}"; }
fill COST "$cost"
fill TABLE "$table"
fill A_START "$a_start"; fill A_END "$a_end"; fill B_START "$b_start"; fill B_END "$b_end"
fill A_DAYS "$a_days"; fill B_DAYS "$b_days"
fill SERVICE "${SERVICE:-%}"; fill DETAIL "${DETAIL:-%}"
if grep -q '{{' <<< "$sql"; then echo "Unfilled placeholder in $sql_file" >&2; exit 1; fi
if [ -n "${DRY_RUN:-}" ]; then printf '%s\n' "$sql"; exit 0; fi

if [ "$runner" = bq ]; then
  # SQL goes through stdin: passed as an argument, a leading "-- comment" is parsed by bq as a flag.
  bq query --nouse_legacy_sql ${BILLING_PROJECT:+--project_id="$BILLING_PROJECT"} \
    --maximum_bytes_billed="${MAX_BYTES:-100000000000}" --format=csv --max_rows=1000 <<< "$sql"
  exit 0
fi

# Athena: the SQL goes through a file:// parameter for the same reason (a leading "--" would look like a flag).
tmp="$(mktemp "${TMPDIR:-/tmp}/bill-jump.XXXXXX")"; trap 'rm -f "$tmp"' EXIT
printf '%s\n' "$sql" > "$tmp"
qid="$(aws athena start-query-execution \
  --query-string "file://$tmp" \
  --work-group "${ATHENA_WORKGROUP:-primary}" \
  ${ATHENA_OUTPUT:+--result-configuration OutputLocation="$ATHENA_OUTPUT"} \
  --query 'QueryExecutionId' --output text)"
while :; do
  state="$(aws athena get-query-execution --query-execution-id "$qid" --query 'QueryExecution.Status.State' --output text)"
  case "$state" in
    SUCCEEDED) break ;;
    FAILED|CANCELLED)
      aws athena get-query-execution --query-execution-id "$qid" --query 'QueryExecution.Status.StateChangeReason' --output text >&2
      exit 1 ;;
    *) sleep 2 ;;
  esac
done
out="$(aws athena get-query-execution --query-execution-id "$qid" --query 'QueryExecution.ResultConfiguration.OutputLocation' --output text)"
aws s3 cp "$out" -
