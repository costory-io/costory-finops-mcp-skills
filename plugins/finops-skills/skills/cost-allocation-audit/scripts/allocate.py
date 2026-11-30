#!/usr/bin/env python3
"""Cost allocation audit helper. Standard library only, reads local CSV files, writes nothing.

Input, one of:
  * the result of sql/<source>/02-extract.sql saved as CSV
    (columns: account_id, account_name, account_path, resource_group, service, charge_class, tags, cost)
  * a raw FOCUS cost export CSV (Azure FOCUS export or any FOCUS 1.x CSV) with --focus

What it prints (all figures measured from the file for the period it covers):
  1. spend by charge class (allocatable vs excluded) and coverage by spend per tag key
  2. value variants per owner key (team=payments vs Payments vs payment)
  3. allocatable spend with none of the owner keys, by account: input for structure rules
  4. with --rules: allocation per team and shared bucket, spend per rule, and the residual unallocated spend

Usage:
  python3 allocate.py extract.csv --keys user_team,user_owner
  python3 allocate.py extract.csv --keys user_team --rules rules.yaml
  python3 allocate.py focus.csv --focus --keys team,owner --rules rules.yaml
"""
import argparse
import csv
import json
import re
import sys
from collections import defaultdict

FIELDS = ("account_id", "account_name", "account_path", "resource_group", "service", "charge_class")
MATCHABLE = FIELDS[:5]


# ---------------------------------------------------------------- input

def parse_tags(raw):
    raw = (raw or "").strip()
    if not raw:
        return {}
    try:
        obj = json.loads(raw)
    except ValueError:
        try:  # older Azure exports omit the outer braces
            obj = json.loads("{" + raw + "}")
        except ValueError:
            return {}
    if not isinstance(obj, dict):
        return {}
    return {str(k): str(v) for k, v in obj.items() if v is not None and str(v).strip() != ""}


def classify_focus(row):
    cat = row.get("ChargeCategory", "")
    if cat == "Tax":
        return "excluded:tax"
    if cat == "Credit":
        return "excluded:credit"
    if cat == "Adjustment":
        return "excluded:adjustment"
    if row.get("ChargeClass", "") == "Correction":
        return "excluded:correction"
    if cat == "Purchase":
        return "excluded:purchase"
    if row.get("CommitmentDiscountStatus", "") == "Unused":
        return "excluded:commitment_unused"
    pub, prov = row.get("PublisherName", ""), row.get("ProviderName", "")
    if pub and prov and pub != prov:  # heuristic for marketplace / third-party charges (verify on your data)
        return "excluded:marketplace"
    return "allocatable"


def to_float(value):
    try:
        return float(value or 0)
    except ValueError:
        return 0.0


def load(path, focus):
    """Aggregate rows into {(fields..., tags_json): [cost, lines]} to keep memory flat on raw exports."""
    agg = defaultdict(lambda: [0.0, 0])
    with open(path, newline="", encoding="utf-8-sig") as f:
        for row in csv.DictReader(f):
            if focus:
                rec = (
                    row.get("SubAccountId", ""),
                    row.get("SubAccountName", ""),
                    "",
                    row.get("x_ResourceGroupName", ""),
                    row.get("ServiceName", ""),
                    classify_focus(row),
                )
                cost = to_float(row.get("EffectiveCost"))
            else:
                rec = tuple(row.get(k, "") or "" for k in FIELDS)
                cost = to_float(row.get("cost"))
            tags = parse_tags(row.get("Tags" if focus else "tags"))
            key = rec + (json.dumps(tags, sort_keys=True),)
            agg[key][0] += cost
            agg[key][1] += 1
    records = []
    for key, (cost, lines) in agg.items():
        rec = dict(zip(FIELDS, key[:-1]))
        rec["tags"] = json.loads(key[-1])
        rec["cost"] = cost
        rec["lines"] = lines
        records.append(rec)
    return records


# ---------------------------------------------------------------- rules (tiny YAML subset)

def _strip_comment(line):
    out, quote = [], None
    for i, ch in enumerate(line):
        if quote:
            if ch == quote:
                quote = None
        elif ch in "'\"":
            quote = ch
        elif ch == "#" and (i == 0 or line[i - 1].isspace()):
            break
        out.append(ch)
    return "".join(out).rstrip()


def _scalar(text):
    text = text.strip()
    if len(text) >= 2 and text[0] == text[-1] == "'":
        return text[1:-1].replace("''", "'")
    if len(text) >= 2 and text[0] == text[-1] == '"':
        return text[1:-1]  # no escape processing: write regexes in single quotes
    if text.startswith("[") and text.endswith("]"):
        return [_scalar(p) for p in text[1:-1].split(",") if p.strip()]
    if text.lower() in ("true", "false"):
        return text.lower() == "true"
    return text


_KV = re.compile(r"^(.*?):(?:\s+(.*))?$")


def parse_rules(text):
    """Supports the format of references/rules.example.yaml: an optional 'aliases:' mapping
    (canonical: [variant, ...]) and a 'rules:' list of mappings with one nested 'match:' mapping.
    Not a general YAML parser."""
    aliases, rules = {}, []
    section, rule, in_match, item_indent = None, None, False, 0
    for lineno, raw in enumerate(text.splitlines(), 1):
        line = _strip_comment(raw)
        if not line.strip():
            continue
        indent = len(line) - len(line.lstrip(" "))
        body = line.strip()
        if indent == 0:
            m = _KV.match(body)
            if not m or m.group(2):
                raise ValueError(f"line {lineno}: expected 'aliases:' or 'rules:'")
            section, rule, in_match = m.group(1).strip(), None, False
            continue
        if section == "aliases":
            m = _KV.match(body)
            if not m or m.group(2) is None:
                raise ValueError(f"line {lineno}: expected 'canonical: [variant, ...]'")
            variants = _scalar(m.group(2))
            aliases[_scalar(m.group(1))] = variants if isinstance(variants, list) else [variants]
            continue
        if section != "rules":
            raise ValueError(f"line {lineno}: unknown section {section!r}")
        if body.startswith("- "):
            rule, in_match, item_indent = {"match": {}}, False, indent
            rules.append(rule)
            body, indent = body[2:].strip(), indent + 2
        if rule is None:
            raise ValueError(f"line {lineno}: rule fields before '- '")
        m = _KV.match(body)
        if not m:
            raise ValueError(f"line {lineno}: expected 'key: value'")
        key, value = m.group(1).strip(), m.group(2)
        if in_match and indent > item_indent + 2:
            rule["match"][key] = str(_scalar(value or ""))
            continue
        in_match = False
        if key == "match" and value is None:
            in_match = True
        elif key == "match":
            raise ValueError(f"line {lineno}: put match conditions on their own indented lines")
        else:
            rule[key] = _scalar(value or "")
    for i, r in enumerate(rules, 1):
        r.setdefault("name", f"rule {i}")
        if ("team" in r) == ("shared" in r):
            raise ValueError(f"{r['name']}: set exactly one of team or shared")
        if not r["match"]:
            raise ValueError(f"{r['name']}: empty match (a catch-all hides the residual; leave it out)")
        for field in r["match"]:
            if field not in MATCHABLE and not field.startswith("tag:"):
                raise ValueError(f"{r['name']}: unknown match field {field!r}")
        r["_re"] = {f: re.compile(p, re.IGNORECASE) for f, p in r["match"].items()}
    lookup = {}
    for canonical, variants in aliases.items():
        for v in [canonical] + list(variants):
            lookup[str(v).strip().lower()] = canonical
    return rules, lookup


def field_value(rec, field):
    if field.startswith("tag:"):
        return rec["tags"].get(field[4:], "")
    return rec.get(field, "")


_TPL = re.compile(r"\{tag:([^}]+)\}")


def apply_rules(rec, rules, lookup):
    for r in rules:
        if not all(rx.search(field_value(rec, f)) for f, rx in r["_re"].items()):
            continue
        if "shared" in r:
            return r["name"], "shared", str(r["shared"])
        missing = []

        def sub(m):
            v = rec["tags"].get(m.group(1), "")
            if not v.strip():
                missing.append(m.group(1))
            return v
        team = _TPL.sub(sub, str(r["team"])).strip()
        if missing or not team:
            continue  # template needs a tag this row does not have: fall through to the next rule
        return r["name"], "team", lookup.get(team.lower(), team)
    return None, "unallocated", ""


# ---------------------------------------------------------------- report

def money(x):
    return f"{x:,.2f}"


def pct(part, whole):
    return f"{100 * part / whole:.1f}%" if whole else "n/a"


def table(rows, headers):
    widths = [max(len(str(h)), *(len(str(r[i])) for r in rows)) if rows else len(str(h)) for i, h in enumerate(headers)]
    print("  " + "  ".join(str(h).ljust(w) for h, w in zip(headers, widths)))
    for r in rows:
        print("  " + "  ".join(str(c).rjust(w) if isinstance(c, str) and c[:1].isdigit() else str(c).ljust(w)
                               for c, w in zip(r, widths)))


def normalize_value(v):
    v = re.sub(r"[^a-z0-9]", "", v.lower())
    return v[:-1] if len(v) > 3 and v.endswith("s") else v


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("csv")
    ap.add_argument("--focus", action="store_true", help="input is a raw FOCUS export CSV")
    ap.add_argument("--keys", default="", help="owner tag keys, comma-separated, as spelled in the data")
    ap.add_argument("--rules", help="rules YAML (first match wins)")
    ap.add_argument("--top", type=int, default=15)
    args = ap.parse_args()

    records = load(args.csv, args.focus)
    keys = [k.strip() for k in args.keys.split(",") if k.strip()]
    alloc = [r for r in records if r["charge_class"] == "allocatable"]
    total = sum(r["cost"] for r in records)
    alloc_total = sum(r["cost"] for r in alloc)
    alloc_lines = sum(r["lines"] for r in alloc)

    print("All figures are measured from the input file, for the period it covers.\n")
    print("1. What the bill is made of")
    by_class = defaultdict(float)
    for r in records:
        by_class[r["charge_class"]] += r["cost"]
    table([(c, money(v), pct(v, total)) for c, v in sorted(by_class.items(), key=lambda x: -abs(x[1]))],
          ("charge_class", "cost", "share"))
    print(f"  Denominator for coverage (allocatable): {money(alloc_total)}\n")

    print("2. Coverage by spend per tag key (allocatable spend only)")
    per_key, per_key_lines = defaultdict(float), defaultdict(int)
    for r in alloc:
        for k in r["tags"]:
            per_key[k] += r["cost"]
            per_key_lines[k] += r["lines"]
    rows = []
    for k, v in sorted(per_key.items(), key=lambda x: -x[1])[: args.top]:
        rows.append((k, money(v), pct(v, alloc_total)) + ((pct(per_key_lines[k], alloc_lines),) if args.focus else ()))
    table(rows, ("key", "tagged cost", "by spend") + (("by lines",) if args.focus else ()))
    if keys:
        owned = sum(r["cost"] for r in alloc if any(k in r["tags"] for k in keys))
        print(f"  Any of {', '.join(keys)}: {money(owned)} = {pct(owned, alloc_total)} of allocatable spend")
    if not args.focus:
        print("  (The extract only carries the keys passed to 02-extract.sql; check 01 lists every key.)")
    print()

    for k in keys:
        groups = defaultdict(lambda: defaultdict(float))
        for r in alloc:
            v = r["tags"].get(k)
            if v:
                groups[normalize_value(v)][v] += r["cost"]
        drift = [(g, vs) for g, vs in groups.items() if len(vs) > 1]
        print(f"3. Value variants for '{k}': {len(groups)} distinct values after normalization, {len(drift)} with variants")
        for g, vs in sorted(drift, key=lambda x: -sum(x[1].values()))[: args.top]:
            print("  " + ", ".join(f"{v} ({money(c)})" for v, c in sorted(vs.items(), key=lambda x: -x[1])))
        print()

    if keys:
        print(f"4. Allocatable spend with none of {', '.join(keys)}, by account (input for structure rules)")
        un = defaultdict(lambda: [0.0, defaultdict(float)])
        for r in alloc:
            if not any(k in r["tags"] for k in keys):
                a = (r["account_id"], r["account_name"], r["account_path"] or r["resource_group"])
                un[a][0] += r["cost"]
                un[a][1][r["service"]] += r["cost"]
        untagged = sum(v[0] for v in un.values())
        rows = [(a[0], a[1], a[2], money(v[0]), pct(v[0], alloc_total), max(v[1], key=v[1].get))
                for a, v in sorted(un.items(), key=lambda x: -x[1][0])[: args.top]]
        table(rows, ("account_id", "account_name", "path/group", "untagged", "of alloc.", "top service"))
        print(f"  Total untagged: {money(untagged)} = {pct(untagged, alloc_total)}\n")

    if args.rules:
        with open(args.rules, encoding="utf-8") as f:
            rules, lookup = parse_rules(f.read())
        per_rule, per_owner, residual = defaultdict(float), defaultdict(float), defaultdict(float)
        for r in alloc:
            name, kind, owner = apply_rules(r, rules, lookup)
            if kind == "unallocated":
                residual[(r["account_id"], r["account_name"], r["service"])] += r["cost"]
                continue
            per_rule[name] += r["cost"]
            per_owner[(kind, owner)] += r["cost"]
        print("5. Draft rules applied (first match wins). Estimate until owners confirm the mapping.")
        table([(r["name"], money(per_rule.get(r["name"], 0.0)), pct(per_rule.get(r["name"], 0.0), alloc_total),
                "" if per_rule.get(r["name"]) else "matches nothing: check or drop") for r in rules],
              ("rule", "matched", "of alloc.", "note"))
        print()
        table([(kind, owner, money(v), pct(v, alloc_total))
               for (kind, owner), v in sorted(per_owner.items(), key=lambda x: (x[0][0], -x[1]))],
              ("kind", "owner", "cost", "of alloc."))
        res = sum(residual.values())
        print(f"\n  Residual unallocated: {money(res)} = {pct(res, alloc_total)} of allocatable spend")
        rows = [(a[0], a[1], a[2], money(v), pct(v, alloc_total))
                for a, v in sorted(residual.items(), key=lambda x: -x[1])[: args.top]]
        if rows:
            print("  Top residual lines:")
            table(rows, ("account_id", "account_name", "service", "cost", "of alloc."))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as e:
        sys.exit(f"error: {e}")
