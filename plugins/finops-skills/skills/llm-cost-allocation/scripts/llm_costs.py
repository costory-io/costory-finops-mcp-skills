#!/usr/bin/env python3
"""Per-key / per-workspace / per-project LLM cost: provider usage x a price book, reconciled to the provider's cost total.

Read-only. Stdlib only. Admin keys come from env vars and are never printed or written anywhere.
  ANTHROPIC_ADMIN_KEY  (Claude Console Admin API key, sk-ant-admin01-...)
  OPENAI_ADMIN_KEY     (OpenAI organization Admin key)

Examples:
  python3 llm_costs.py --provider anthropic --start 2026-10-01 --end 2026-11-01 \
      --prices https://raw.githubusercontent.com/BerriAI/litellm/<SHA>/model_prices_and_context_window.json \
      --mapping teams.csv --out anthropic_2026-10.csv
  python3 llm_costs.py --provider openai --start 2026-10-01 --end 2026-11-01 --prices prices.json --prices overrides.json
Output: one CSV row per (scope, api key, model, tier...) with computed USD (list-price estimate),
plus a RECONCILIATION line on stderr comparing the computed total with the provider-reported total.
"""
import argparse, csv, hashlib, json, os, sys, urllib.error, urllib.parse, urllib.request
from collections import defaultdict
from datetime import datetime, timedelta, timezone

ANTHROPIC = "https://api.anthropic.com/v1/organizations"
OPENAI = "https://api.openai.com/v1/organization"
ANTHROPIC_VERSION = "2026-10-21"          # value used in the current Admin API docs examples
ANALYTICS_BETA = "analytics-usage-cost-2026-08-24"
TIER_SUFFIX = {"batch": "_batches", "flex": "_flex", "flex_discount": "_flex", "priority": "_priority",
               "priority_on_demand": "_priority", "fast": "_priority"}
STANDARD_TIERS = {None, "standard", "default"}


def get(url, params, headers):
    """GET with repeated query keys. Returns parsed JSON. Never logs headers (they hold the key)."""
    q = urllib.parse.urlencode(params, doseq=True)
    req = urllib.request.Request(f"{url}?{q}", headers={**headers, "User-Agent": "llm-cost-allocation-skill/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", "replace")[:500]
        raise RuntimeError(f"HTTP {e.code} on {url.split('/v1/')[1]}: {body}") from None


def paged(url, params, headers):
    """Follow has_more / next_page (same cursor field names on both providers)."""
    page = None
    while True:
        p = dict(params, **({"page": page} if page else {}))
        body = get(url, p, headers)
        yield body
        if not body.get("has_more"):
            return
        page = body["next_page"]


def windows(start, end, days=31):
    """Split [start, end) into chunks of at most `days` (provider limits on range per request)."""
    cur = start
    while cur < end:
        nxt = min(cur + timedelta(days=days), end)
        yield cur, nxt
        cur = nxt


def iso(d):
    return d.strftime("%Y-%m-%dT%H:%M:%SZ")


def load_prices(sources):
    """Merge price books (later file wins per model key). Returns (prices, fingerprint lines)."""
    prices, prints = {}, []
    for src in sources:
        if src.startswith("http"):
            with urllib.request.urlopen(src, timeout=60) as r:
                raw = r.read()
        else:
            with open(src, "rb") as f:
                raw = f.read()
        prints.append(f"{src} sha256={hashlib.sha256(raw).hexdigest()[:16]}")
        for k, v in json.loads(raw).items():
            if isinstance(v, dict):
                prices[k] = {**prices.get(k, {}), **v}
    return prices, prints


def lookup(prices, model, provider):
    if not model:
        return None
    cands = [model, f"{provider}/{model}"]
    if model.startswith("ft:"):                      # ft:gpt-4.1-2025-04-14:org::id -> ft:gpt-4.1-2025-04-14
        cands.insert(0, "ft:" + model.split(":")[1])
    for c in cands:
        if c in prices and "input_cost_per_token" in prices[c]:
            return prices[c]
    return None


def rate(entry, base, tier, long_ctx, flags):
    """Per-token USD for one token class. Tries tier and long-context variants, flags every fallback."""
    sfx = TIER_SUFFIX.get(tier, "")
    if tier not in STANDARD_TIERS and tier not in TIER_SUFFIX:
        flags.add(f"unknown_tier_{tier}_priced_at_standard")
    if long_ctx:
        for k in sorted(entry):
            if k.startswith(base + "_above_") and k.endswith("k_tokens" + sfx) and "hr" not in k[len(base):]:
                return entry[k]
        flags.add("long_context_rate_missing")
    if sfx and base + sfx in entry:
        return entry[base + sfx]
    if sfx == "_batches" and base in entry:
        flags.add("batch_rate_derived_50pct")
        return entry[base] * 0.5
    if sfx:
        flags.add(f"{tier}_priced_at_standard")
    return entry.get(base)


def anthropic(args, prices, key):
    h = {"x-api-key": key, "anthropic-version": ANTHROPIC_VERSION}
    dims = ["api_key_id", "workspace_id", "model", "service_tier", "context_window", "inference_geo", "speed"]
    rows = defaultdict(lambda: defaultdict(float))
    for a, b in windows(args.start, args.end):
        params = {"starting_at": iso(a), "ending_at": iso(b), "bucket_width": "1d", "limit": 31, "group_by[]": dims}
        for body in paged(f"{ANTHROPIC}/usage_report/messages", params, h):
            for bucket in body["data"]:
                for r in bucket["results"]:
                    k = tuple(r.get(d) for d in dims)
                    t = rows[k]
                    t["uncached_in"] += r.get("uncached_input_tokens", 0)
                    cc = r.get("cache_creation") or {}
                    t["cache_write_5m"] += cc.get("ephemeral_5m_input_tokens", 0)
                    t["cache_write_1h"] += cc.get("ephemeral_1h_input_tokens", 0)
                    t["cache_read"] += r.get("cache_read_input_tokens", 0)
                    t["output"] += r.get("output_tokens", 0)
                    t["web_search"] += (r.get("server_tool_use") or {}).get("web_search_requests", 0)
    out = []
    for (key_id, ws, model, tier, ctx, geo, speed), t in rows.items():
        flags, e = set(), lookup(prices, model, "anthropic")
        usd = None
        if e is None:
            flags.add("model_not_in_price_book")
        else:
            long_ctx = ctx == "200k-1M"
            r_in = rate(e, "input_cost_per_token", tier, long_ctx, flags)
            r_out = rate(e, "output_cost_per_token", tier, long_ctx, flags)
            r_w5 = rate(e, "cache_creation_input_token_cost", tier, long_ctx, flags)
            r_w1 = rate(e, "cache_creation_input_token_cost_above_1hr", tier, False, flags) or (2 * r_in if r_in else None)
            r_rd = rate(e, "cache_read_input_token_cost", tier, long_ctx, flags)
            parts = [(t["uncached_in"], r_in), (t["output"], r_out), (t["cache_write_5m"], r_w5),
                     (t["cache_write_1h"], r_w1), (t["cache_read"], r_rd)]
            if any(n and r is None for n, r in parts):
                flags.add("token_class_unpriced")
            usd = sum(n * (r or 0) for n, r in parts)
            if geo == "us":
                usd *= 1.1                                         # US-only inference (Claude 4.6+), all token classes
            ws_fee = ((e.get("search_context_cost_per_query") or {}).get("search_context_size_medium") or 0.01)
            usd += t["web_search"] * ws_fee                       # $10 per 1,000 searches on the Claude API
            if speed == "fast":
                flags.add("fast_mode_unpriced_add_override")
            if tier and tier.startswith("priority"):
                flags.add("priority_tier_check_commitment")
        out.append({"provider": "anthropic", "scope": ws or "default_workspace", "api_key_id": key_id or "no_api_key",
                    "model": model, "service_tier": tier, "context_window": ctx, "inference_geo": geo, "speed": speed,
                    **{k: int(v) for k, v in t.items()}, "computed_usd": usd, "flags": ";".join(sorted(flags))})
    return out, anthropic_reported(args, h)


def anthropic_reported(args, h):
    """Provider-reported USD by api key. Analytics cost endpoint (beta) first, legacy cost_report total as fallback."""
    by_key, total = defaultdict(float), 0.0
    try:
        for a, b in windows(args.start, args.end):
            params = {"starting_at": iso(a), "ending_at": iso(b), "group_by[]": ["api_key_id"], "limit": 1000}
            for body in paged(f"{ANTHROPIC}/analytics/cost", params, {**h, "anthropic-beta": ANALYTICS_BETA}):
                for r in body["data"]:
                    usd = float(r["cost"]["amount"]) / 100          # amounts are cents, decimal strings
                    by_key[r["group"].get("api_key_id") or "no_api_key"] += usd
                    total += usd
        return total, by_key, "analytics/cost (beta, post-discount pre-credit)"
    except RuntimeError as e:
        print(f"note: analytics cost endpoint unavailable ({e}); falling back to legacy cost_report", file=sys.stderr)
    total = 0.0
    for a, b in windows(args.start, args.end):
        params = {"starting_at": iso(a), "ending_at": iso(b), "bucket_width": "1d", "limit": 31}
        for body in paged(f"{ANTHROPIC}/cost_report", params, h):
            total += sum(float(r["amount"]) / 100 for bk in body["data"] for r in bk["results"])
    return total, {}, "cost_report (legacy, excludes Priority Tier)"


def openai(args, prices, key):
    h = {"Authorization": f"Bearer {key}"}
    dims = ["project_id", "api_key_id", "model", "batch", "service_tier"]
    rows = defaultdict(lambda: defaultdict(float))
    for a, b in windows(args.start, args.end):
        params = {"start_time": int(a.timestamp()), "end_time": int(b.timestamp()), "bucket_width": "1d",
                  "limit": 31, "group_by": dims}
        for body in paged(f"{OPENAI}/usage/completions", params, h):
            for bucket in body["data"]:
                for r in bucket["results"]:
                    t = rows[tuple(r.get(d) for d in dims)]
                    cached = r.get("input_cached_tokens") or 0
                    w30 = r.get("input_cache_write_30m_tokens") or 0
                    w12 = r.get("input_cache_write_12h_tokens") or 0
                    w_all = r.get("input_cache_write_tokens") or 0
                    w30 = max(w30, w_all - w12)          # older rows: only the 30m + 12h total is present
                    # input_tokens includes cached and cache-write tokens: remove both from the uncached class
                    t["uncached_in"] += (r.get("input_tokens") or 0) - cached - w30 - w12
                    t["cache_read"] += cached
                    t["cache_write_30m"] += w30
                    t["cache_write_12h"] += w12
                    t["output"] += r.get("output_tokens", 0)
    out = []
    for (proj, key_id, model, batch, tier), t in rows.items():
        flags, e = set(), lookup(prices, model, "openai")
        tier = "batch" if batch else (tier or "default")
        usd = None
        if e is None:
            flags.add("model_not_in_price_book")
        else:
            r_in = rate(e, "input_cost_per_token", tier, False, flags)
            r_out = rate(e, "output_cost_per_token", tier, False, flags)
            r_rd = rate(e, "cache_read_input_token_cost", tier, False, flags) or r_in
            # Cache writes: LiteLLM `cache_creation_input_token_cost` (30m) and `..._above_12hr` (12h).
            r_w30 = rate(e, "cache_creation_input_token_cost", tier, False, flags) if t["cache_write_30m"] else None
            r_w12 = rate(e, "cache_creation_input_token_cost_above_12hr", tier, False, flags) if t["cache_write_12h"] else None
            if t["cache_write_30m"] and r_w30 is None:
                flags.add("cache_write_30m_priced_as_input")
            if t["cache_write_12h"] and r_w12 is None:
                flags.add("cache_write_12h_priced_as_30m_or_input")
            r_w30 = r_w30 if r_w30 is not None else r_in
            r_w12 = r_w12 if r_w12 is not None else r_w30
            usd = (t["uncached_in"] * (r_in or 0) + t["cache_read"] * (r_rd or 0) + t["output"] * (r_out or 0)
                   + t["cache_write_30m"] * (r_w30 or 0) + t["cache_write_12h"] * (r_w12 or 0))
        out.append({"provider": "openai", "scope": proj or "no_project", "api_key_id": key_id or "no_api_key",
                    "model": model, "service_tier": tier, **{k: int(v) for k, v in t.items()},
                    "computed_usd": usd, "flags": ";".join(sorted(flags))})
    return out, openai_reported(args, h)


def openai_reported(args, h):
    """Provider-reported USD from /organization/costs, by api key when that grouping is accepted."""
    for group in (["api_key_id"], []):
        by_key, total = defaultdict(float), 0.0
        try:
            for a, b in windows(args.start, args.end, days=180):
                params = {"start_time": int(a.timestamp()), "end_time": int(b.timestamp()), "bucket_width": "1d",
                          "limit": 180, **({"group_by": group} if group else {})}
                for body in paged(f"{OPENAI}/costs", params, h):
                    for bk in body["data"]:
                        for r in bk["results"]:
                            v = float(r["amount"]["value"])
                            by_key[r.get("api_key_id") or "no_api_key"] += v
                            total += v
            return total, (by_key if group else {}), f"costs (group_by={group or 'none'})"
        except RuntimeError as e:
            print(f"note: costs with group_by={group} failed ({e})", file=sys.stderr)
    raise SystemExit("could not read /organization/costs")


def load_mapping(path):
    """CSV with columns kind,id,team. kind: api_key | workspace | project."""
    m = {}
    if path:
        with open(path, newline="") as f:
            for r in csv.DictReader(f):
                m[(r["kind"].strip(), r["id"].strip())] = r["team"].strip()
    return m


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--provider", choices=["anthropic", "openai"], required=True)
    ap.add_argument("--start", required=True, help="YYYY-MM-DD, inclusive (UTC)")
    ap.add_argument("--end", required=True, help="YYYY-MM-DD, exclusive (UTC)")
    ap.add_argument("--prices", action="append", required=True,
                    help="price book path or URL (LiteLLM schema); repeat to layer overrides, later wins")
    ap.add_argument("--mapping", help="CSV kind,id,team")
    ap.add_argument("--out", help="output CSV (default stdout)")
    args = ap.parse_args()
    args.start = datetime.strptime(args.start, "%Y-%m-%d").replace(tzinfo=timezone.utc)
    args.end = datetime.strptime(args.end, "%Y-%m-%d").replace(tzinfo=timezone.utc)

    env = "ANTHROPIC_ADMIN_KEY" if args.provider == "anthropic" else "OPENAI_ADMIN_KEY"
    key = os.environ.get(env)
    if not key:
        raise SystemExit(f"{env} is not set (export it in your shell; never pass it as an argument)")
    prices, prints = load_prices(args.prices)
    rows, (rep_total, rep_by_key, rep_src) = (anthropic if args.provider == "anthropic" else openai)(args, prices, key)

    mapping, scope_kind = load_mapping(args.mapping), "workspace" if args.provider == "anthropic" else "project"
    for r in rows:
        r["team"] = mapping.get(("api_key", r["api_key_id"])) or mapping.get((scope_kind, r["scope"])) or "UNMAPPED"
        r["provider_usd_for_key"] = round(rep_by_key[r["api_key_id"]], 2) if r["api_key_id"] in rep_by_key else ""
        r["computed_usd"] = "" if r["computed_usd"] is None else round(r["computed_usd"], 4)
    rows.sort(key=lambda r: -(r["computed_usd"] or 0))
    fields = list(dict.fromkeys(["provider", "team", "scope", "api_key_id", "model", "service_tier"]
                                + [k for r in rows for k in r]))
    fh = open(args.out, "w", newline="") if args.out else sys.stdout
    w = csv.DictWriter(fh, fieldnames=fields, restval="")
    w.writeheader()
    w.writerows(rows)
    fh.flush()

    computed = sum(r["computed_usd"] or 0 for r in rows)
    unpriced = sum(1 for r in rows if r["computed_usd"] == "")
    unmapped = sum(r["computed_usd"] or 0 for r in rows if r["team"] == "UNMAPPED")
    gap = computed - rep_total
    pct = f"{100 * gap / rep_total:+.1f}%" if rep_total else "n/a"
    print(f"RECONCILIATION provider={args.provider} period={args.start:%Y-%m-%d}..{args.end:%Y-%m-%d} "
          f"computed_usd={computed:.2f} (estimate, list price) provider_reported_usd={rep_total:.2f} [{rep_src}] "
          f"gap_usd={gap:+.2f} gap_pct={pct} unpriced_rows={unpriced} unmapped_usd={unmapped:.2f}", file=sys.stderr)
    for p in prints:
        print(f"price_book {p}", file=sys.stderr)


if __name__ == "__main__":
    main()
