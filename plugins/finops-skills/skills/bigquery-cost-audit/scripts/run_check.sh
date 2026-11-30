#!/usr/bin/env bash
# Run one audit check with bq, filling project, region and list prices.
# Usage: run_check.sh <01|02|03|04> <project> <region: eu|us|europe-west1|...> [max_bytes_billed]
# Prices default to EU or US multi-region list prices (Sept 2026). Override any of them with env vars:
#   OD_TIB SLOT_STD SLOT_ENT LOG_ACTIVE LOG_LT PHYS_ACTIVE PHYS_LT
# Set BILLING_PROJECT to run (and bill) the query jobs in another project than the audited one.
set -euo pipefail

check="${1:?check number 01-04}"
project="${2:?project id}"
region="${3:?region, e.g. eu or us}"
max_bytes="${4:-20000000000}" # 20 GB cap (~$0.12 on-demand): JOBS views on busy projects scan several GB

dir="$(cd "$(dirname "$0")/.." && pwd)"
sql_file="$(ls "$dir"/sql/"$check"-*.sql 2>/dev/null | head -1)"
[ -n "$sql_file" ] || { echo "No SQL file for check $check" >&2; exit 1; }

case "$region" in
  eu)  d=(6.25 0.044 0.066 0.02 0.01 0.044 0.022) ;;
  us)  d=(6.25 0.04 0.06 0.02 0.01 0.04 0.02) ;;
  *)   d=(6.25 0.04 0.06 0.02 0.01 0.04 0.02)
       echo "Note: no built-in prices for region '$region'; using US multi-region list prices. Override with env vars." >&2 ;;
esac

sql="$(sed \
  -e "s/{{PROJECT}}/$project/g" \
  -e "s/{{REGION}}/region-$region/g" \
  -e "s/{{OD_TIB}}/${OD_TIB:-${d[0]}}/g" \
  -e "s/{{SLOT_STD}}/${SLOT_STD:-${d[1]}}/g" \
  -e "s/{{SLOT_ENT}}/${SLOT_ENT:-${d[2]}}/g" \
  -e "s/{{LOG_ACTIVE}}/${LOG_ACTIVE:-${d[3]}}/g" \
  -e "s/{{LOG_LT}}/${LOG_LT:-${d[4]}}/g" \
  -e "s/{{PHYS_ACTIVE}}/${PHYS_ACTIVE:-${d[5]}}/g" \
  -e "s/{{PHYS_LT}}/${PHYS_LT:-${d[6]}}/g" \
  "$sql_file")"

# BILLING_PROJECT (optional): run the job in another project, e.g. a sandbox, while reading $project's metadata.
bq query --nouse_legacy_sql --project_id="${BILLING_PROJECT:-$project}" \
  --maximum_bytes_billed="$max_bytes" --format=csv --max_rows=1000 <<< "$sql"
# SQL goes through stdin: passed as an argument, a leading "-- comment" is parsed by bq as a flag.
