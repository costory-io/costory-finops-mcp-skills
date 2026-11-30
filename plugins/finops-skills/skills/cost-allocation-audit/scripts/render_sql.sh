#!/usr/bin/env bash
# Print one audit query with its placeholders filled. It runs nothing: paste the output into the Athena or BigQuery console,
# or pipe it to your own CLI. Read-only SELECTs only.
# Usage: render_sql.sh <aws-cur2|gcp|focus-aws> <01|02> <table> <YYYY-MM> [owner keys, comma-separated]
#   render_sql.sh aws-cur2 01 cur_db.cur2 2026-10
#   render_sql.sh aws-cur2 02 cur_db.cur2 2026-10 user_team,user_owner
#   render_sql.sh gcp 02 billing-prj.billing.gcp_billing_export_resource_v1_XXXX 2026-10 label:team,project_label:team
set -euo pipefail

source_dir="${1:?source: aws-cur2, gcp or focus-aws}"
check="${2:?check: 01 or 02}"
table="${3:?table name}"
month="${4:?month YYYY-MM (use the last full month)}"
keys="${5:-}"

dir="$(cd "$(dirname "$0")/.." && pwd)"
sql_file="$(ls "$dir"/sql/"$source_dir"/"$check"-*.sql 2>/dev/null | head -1)"
[ -n "$sql_file" ] || { echo "No SQL file for $source_dir check $check" >&2; exit 1; }
[[ "$month" =~ ^[0-9]{4}-[0-9]{2}$ ]] || { echo "Month must be YYYY-MM" >&2; exit 1; }

if [ "$check" = "02" ] && [ -z "$keys" ]; then
  echo "Check 02 needs the owner keys, spelled as check 01 shows them (e.g. user_team or label:team)." >&2; exit 1
fi

# 'k1', 'k2' list for the IN (...) filter. Keys with quotes or | are not supported.
key_list=""
IFS=',' read -ra arr <<< "${keys:-,}"
for k in ${arr[@]+"${arr[@]}"}; do
  k="$(echo "$k" | sed -e 's/^ *//' -e 's/ *$//')"
  [ -n "$k" ] || continue
  case "$k" in *"'"*|*"|"*) echo "Unsupported character in key: $k" >&2; exit 1 ;; esac
  key_list="${key_list:+$key_list, }'$k'"
done

sed \
  -e "s|{{TABLE}}|$table|g" \
  -e "s|{{MONTH}}|$month-01|g" \
  -e "s|{{PERIOD}}|$month|g" \
  -e "s|{{INVOICE_MONTH}}|${month/-/}|g" \
  -e "s|{{TAG_KEYS}}|$key_list|g" \
  "$sql_file"
