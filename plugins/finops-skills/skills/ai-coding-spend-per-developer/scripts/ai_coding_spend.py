#!/usr/bin/env python3
"""Pull AI coding tool usage and spend, map it to teams, write per-person rows and a per-team summary.

Read-only. Stdlib only. Keys come from env vars and are never printed or written:
  ANTHROPIC_ADMIN_KEY   Claude Code Analytics API (Claude Console org, API-billed usage)
  CURSOR_ADMIN_KEY      Cursor Admin API (Teams / Enterprise)
  GITHUB_TOKEN          GitHub Copilot seats, usage metrics, AI credit billing (needs --github-org)
Providers without a key are skipped.

Usage:
  python3 ai_coding_spend.py --teams teams.csv --github-org my-org --days 30 \
      --seat-price cursor=30 --extra-seats seats.csv --copilot-per-user --out out/

teams.csv:        email,team[,github_login]
--extra-seats:    tool,email,monthly_usd[,last_active]   (seats no API exposes: Claude Team, ChatGPT/Codex...)
--copilot-per-user: per-user Copilot AI credits from REST (ai_credit/usage with the `user` filter); the org's net
                   overage is allocated to users by their share of gross credits (computed estimate)
--copilot-ai-report: alternative, the per-user "AI usage report" CSV downloaded from GitHub billing (date,model,username,...,net_amount)
"""
import argparse, base64, csv, datetime as dt, json, os, sys, urllib.error, urllib.parse, urllib.request
from collections import defaultdict

UA = "finops-skills-ai-coding-spend/1.0"
ACTIVITY = {"sessions", "active_day", "requests", "interactions", "last_activity"}
COPILOT_LIST = {"business": 19.0, "enterprise": 39.0}  # USD/user/month list prices, June 2026
rows, seats, notes, gh_email = [], [], [], {}


def http(method, url, headers, body=None):
    data = json.dumps(body).encode() if body is not None else None
    if data:
        headers = {**headers, "Content-Type": "application/json"}
    req = urllib.request.Request(url, data=data, method=method, headers={"User-Agent": UA, **headers})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read().decode()
    except urllib.error.HTTPError as e:  # never echo request headers (they carry the key)
        raise RuntimeError(f"HTTP {e.code} on {method} {url.split('?')[0]}: {e.read().decode()[:300]}")
    try:
        return json.loads(raw)
    except ValueError:
        return raw


def add(date, tool, person, metric, value, usd=None, basis="measured", detail=""):
    rows.append({"date": str(date)[:10], "tool": tool, "person": (person or "").lower(), "metric": metric,
                 "value": value, "usd": "" if usd is None else round(usd, 4), "basis": basis, "detail": detail})


def ms(d):
    return int(dt.datetime(d.year, d.month, d.day, tzinfo=dt.timezone.utc).timestamp() * 1000)


def day_of_ms(v):
    return dt.datetime.fromtimestamp(int(v) / 1000, dt.timezone.utc).date()


# ---------------------------------------------------------------- Anthropic
def pull_claude(key, start, end):
    h = {"x-api-key": key, "anthropic-version": "2026-10-21"}
    d = start
    while d <= end:  # the endpoint returns one UTC day per call
        page = None
        while True:
            q = {"starting_at": d.isoformat(), "limit": 1000}
            if page:
                q["page"] = page
            r = http("GET", "https://api.anthropic.com/v1/organizations/usage_report/claude_code?" + urllib.parse.urlencode(q), h)
            for rec in r.get("data", []):
                a = rec.get("actor", {})
                who = a.get("email_address") or "apikey:" + str(a.get("api_key_name"))
                cm = rec.get("core_metrics", {})
                add(d, "claude_code", who, "sessions", cm.get("num_sessions", 0), detail=rec.get("terminal_type", ""))
                add(d, "claude_code", who, "lines_added", cm.get("lines_of_code", {}).get("added", 0))
                for m in rec.get("model_breakdown", []):
                    t = m.get("tokens", {})
                    cents = float(m.get("estimated_cost", {}).get("amount", 0) or 0)
                    add(d, "claude_code", who, "tokens", sum(t.get(k, 0) or 0 for k in ("input", "output", "cache_read", "cache_creation")),
                        usd=cents / 100, basis="provider-estimated", detail=m.get("model", ""))
            if not r.get("has_more"):
                break
            page = r.get("next_page")
        d += dt.timedelta(days=1)
    notes.append("claude_code: Claude Console (API-billed) usage only. Pro/Max/Team/Enterprise subscription usage is not in this API.")


# ---------------------------------------------------------------- Cursor
def pull_cursor(key, start, end):
    h = {"Authorization": "Basic " + base64.b64encode((key + ":").encode()).decode()}
    base = "https://api.cursor.com"
    for m in http("GET", base + "/teams/members", h).get("teamMembers", []):
        if not m.get("isRemoved"):
            seats.append({"tool": "cursor", "person": (m.get("email") or "").lower(), "plan": m.get("role", ""),
                          "last_active": None, "monthly_usd": None})
    s = start
    while s <= end:  # daily usage: 30-day max window; page+pageSize returns inactive users too (isActive)
        e = min(s + dt.timedelta(days=29), end)
        page = 1
        while True:
            r = http("POST", base + "/teams/daily-usage-data", h,
                     {"startDate": ms(s), "endDate": ms(e + dt.timedelta(days=1)) - 1, "page": page, "pageSize": 500})
            for u in r.get("data", []):
                if u.get("isActive"):
                    add(day_of_ms(u["date"]), "cursor", u.get("email"), "active_day", 1, detail=u.get("mostUsedModel") or "")
            if not r.get("pagination", {}).get("hasNextPage"):
                break
            page += 1
        s = e + dt.timedelta(days=1)
    agg = defaultdict(lambda: [0, 0.0, 0.0])  # requests, charged usd, non-chargeable usd
    page = 1
    while True:
        r = http("POST", base + "/teams/filtered-usage-events", h,
                 {"startDate": ms(start), "endDate": ms(end + dt.timedelta(days=1)) - 1, "page": page, "pageSize": 1000})
        for ev in r.get("usageEvents", []):
            k = (day_of_ms(ev["timestamp"]), ev.get("userEmail") or ev.get("serviceAccountName") or "unknown", ev.get("model", ""))
            agg[k][0] += 1
            cents = float(ev.get("chargedCents") or 0)
            agg[k][1 if ev.get("isChargeable") else 2] += cents / 100
        if not r.get("pagination", {}).get("hasNextPage"):
            break
        page += 1
    for (d, who, model), (n, usd, incl) in agg.items():
        add(d, "cursor", who, "requests", n, usd=usd, detail=model)
        if incl:
            add(d, "cursor", who, "included_usage_usd_not_added", round(incl, 4), detail=model)


# ---------------------------------------------------------------- GitHub Copilot
def gh(token, path, params=None):
    h = {"Authorization": "Bearer " + token, "Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2026-03-10"}
    return http("GET", "https://api.github.com" + path + ("?" + urllib.parse.urlencode(params) if params else ""), h)


def pull_copilot(token, org, start, end, ai_report, per_user=False):
    page = 1
    while True:
        r = gh(token, f"/orgs/{org}/copilot/billing/seats", {"per_page": 100, "page": page})
        for st in r.get("seats", []):
            a = st.get("assignee") or {}
            la = (st.get("last_activity_at") or "")[:10] or None
            if a.get("email"):  # usually null: GitHub only returns a public profile email
                gh_email["gh:" + a["login"].lower()] = a["email"].lower()
            seats.append({"tool": "copilot", "person": "gh:" + (a.get("login") or "").lower(), "plan": st.get("plan_type", ""),
                          "last_active": la, "monthly_usd": COPILOT_LIST.get(st.get("plan_type"))})
            if la and la >= start.isoformat():
                add(la, "copilot", "gh:" + a.get("login", "").lower(), "last_activity", 1, detail=st.get("last_activity_editor") or "")
        if len(r.get("seats", [])) < 100:
            break
        page += 1
    try:  # per-user engagement, latest 28 days (report files behind signed links; no auth header sent to them)
        rep = gh(token, f"/orgs/{org}/copilot/metrics/reports/users-28-day/latest")
        for link in rep.get("download_links", []):
            raw = http("GET", link, {})
            recs = raw if isinstance(raw, list) else [json.loads(x) for x in str(raw).splitlines() if x.strip()]
            for x in recs:
                if x.get("user_initiated_interaction_count"):
                    add(x.get("day"), "copilot", "gh:" + str(x.get("user_login", "")).lower(), "interactions",
                        x["user_initiated_interaction_count"], detail="agent" if x.get("used_agent") else "")
                if x.get("ai_credits_used"):  # gross credits consumed, a usage measure (not billed money: the pool absorbs it)
                    add(x.get("day"), "copilot", "gh:" + str(x.get("user_login", "")).lower(), "ai_credits_used",
                        x["ai_credits_used"], detail="usage metrics report")
    except RuntimeError as e:
        notes.append(f"copilot usage metrics skipped ({e}). Needs the Copilot usage metrics policy enabled and read:org.")
    if ai_report:  # per-user AI credits from the AI usage report downloaded from billing settings
        with open(ai_report, newline="") as f:
            for x in csv.DictReader(f):
                d = (x.get("date") or "")[:10]
                if d and start.isoformat() <= d <= end.isoformat():
                    add(d, "copilot", "gh:" + (x.get("username") or "").lower(), "ai_credits",
                        x.get("quantity", ""), usd=float(x.get("net_amount") or 0), detail=x.get("model", ""))
        return
    months = sorted({(start + dt.timedelta(days=i)).strftime("%Y-%m") for i in range((end - start).days + 1)})
    logins = sorted({st["person"][3:] for st in seats if st["tool"] == "copilot" and st["person"] != "gh:"})
    for ym in months:
        y, m = ym.split("-")
        q = {"year": int(y), "month": int(m)}
        try:
            r = gh(token, f"/organizations/{org}/settings/billing/ai_credit/usage", q)
        except RuntimeError as e:
            notes.append(f"copilot ai_credit usage {ym} skipped ({e})")
            continue
        items = r.get("usageItems", [])
        net_total = sum(float(it.get("netAmount") or 0) for it in items)
        gross = {}
        if per_user:  # same endpoint, `user` filter: one call per seat holder and month (mind the REST rate limit)
            for login in logins:
                try:
                    ru = gh(token, f"/organizations/{org}/settings/billing/ai_credit/usage", {**q, "user": login})
                except RuntimeError as e:
                    notes.append(f"copilot ai_credit usage {ym} user {login} skipped ({e})")
                    continue
                g = sum(float(it.get("grossAmount") or 0) for it in ru.get("usageItems", []))
                if g:
                    gross[login] = g
                    add(ym + "-01", "copilot", "gh:" + login, "ai_credits_gross_usd", round(g, 4),
                        detail="gross credits at list rate, before the pool (measured)")
        if gross and sum(gross.values()) > 0:
            tot = sum(gross.values())
            for login, g in gross.items():  # pooled overage has no per-user owner: allocate it by share of gross usage
                add(ym + "-01", "copilot", "gh:" + login, "ai_credits_overage_share", round(g / tot, 4),
                    usd=net_total * g / tot, basis="computed-estimate", detail="org net overage x share of gross credits")
        else:
            for it in items:
                add(ym + "-01", "copilot", "(org pool)", "ai_credits", it.get("netQuantity", ""), usd=float(it.get("netAmount") or 0),
                    detail=f"{it.get('model', '')} month total")
    if not per_user:
        notes.append("copilot: AI credit overage is an org-level month total ('(org pool)'). "
                     "Pass --copilot-per-user (REST, one call per seat and month) or --copilot-ai-report for per-user.")


# ---------------------------------------------------------------- join + summary
def load_teams(path):
    email_team, login_email = {}, {}
    if path:
        with open(path, newline="") as f:
            for x in csv.DictReader(f):
                e = (x.get("email") or "").strip().lower()
                email_team[e] = (x.get("team") or "").strip() or "(unmapped)"
                if (x.get("github_login") or "").strip():
                    login_email["gh:" + x["github_login"].strip().lower()] = e
    return email_team, login_email


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--teams"); p.add_argument("--github-org"); p.add_argument("--days", type=int, default=30)
    p.add_argument("--seat-price", action="append", default=[], help="tool=USD per seat per month, e.g. cursor=30")
    p.add_argument("--extra-seats"); p.add_argument("--copilot-ai-report"); p.add_argument("--out", default=".")
    p.add_argument("--copilot-per-user", action="store_true",
                   help="per-user Copilot AI credits from REST (ai_credit/usage?user=), overage allocated by gross share")
    a = p.parse_args()
    end = dt.datetime.now(dt.timezone.utc).date() - dt.timedelta(days=1)
    start = end - dt.timedelta(days=a.days - 1)
    prices = {k: float(v) for k, v in (s.split("=", 1) for s in a.seat_price)}
    env = os.environ
    for name, key, fn, args in [("claude_code", "ANTHROPIC_ADMIN_KEY", pull_claude, ()),
                                ("cursor", "CURSOR_ADMIN_KEY", pull_cursor, ()),
                                ("copilot", "GITHUB_TOKEN", pull_copilot, (a.github_org, start, end, a.copilot_ai_report, a.copilot_per_user))]:
        if not env.get(key) or (name == "copilot" and not a.github_org):
            notes.append(f"{name}: skipped (no {key}{' or --github-org' if name == 'copilot' else ''})")
            continue
        try:
            fn(env[key], *(args or (start, end)))
        except RuntimeError as e:
            notes.append(f"{name}: failed, {e}")
    if a.extra_seats:
        with open(a.extra_seats, newline="") as f:
            for x in csv.DictReader(f):
                seats.append({"tool": x["tool"], "person": x["email"].strip().lower(), "plan": "manual",
                              "last_active": (x.get("last_active") or "")[:10] or None, "monthly_usd": float(x["monthly_usd"] or 0)})
                if (x.get("last_active") or "")[:10] >= start.isoformat():
                    add(x["last_active"][:10], x["tool"], x["email"], "last_activity", 1, detail="manual")
    email_team, login_email = load_teams(a.teams)
    login_email = {**gh_email, **login_email}  # the team CSV wins over profile emails
    person = lambda who: login_email.get(who, who)
    team = lambda who: "(org pool)" if who == "(org pool)" else email_team.get(person(who), "(unmapped)")

    os.makedirs(a.out, exist_ok=True)
    with open(os.path.join(a.out, "ai_coding_rows.csv"), "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=["date", "tool", "person", "team", "metric", "value", "usd", "basis", "detail"])
        w.writeheader()
        for r in rows:
            w.writerow({**r, "person": person(r["person"]), "team": team(r["person"])})

    cutoff = (end - dt.timedelta(days=29)).isoformat()
    active_recent = {(r["tool"], person(r["person"])) for r in rows if r["metric"] in ACTIVITY and r["date"] >= cutoff}
    s = defaultdict(lambda: {"active": set(), "seats": 0, "unused": 0, "usage_usd": 0.0, "seat_usd": 0.0, "est": False})
    for r in rows:
        t = s[team(r["person"])]
        if r["metric"] in ACTIVITY and r["person"] != "(org pool)":
            t["active"].add(person(r["person"]))
        if r["usd"] != "" and r["metric"] != "included_usage_usd_not_added":
            t["usage_usd"] += float(r["usd"])
            t["est"] |= r["basis"] != "measured"
    missing = set()
    for st in seats:
        t = s[team(st["person"])]
        t["seats"] += 1
        used = (st["tool"], person(st["person"])) in active_recent or (st["last_active"] or "") >= cutoff
        t["unused"] += 0 if used else 1
        price = prices.get(st["tool"], st["monthly_usd"])
        if price is None:
            missing.add(st["tool"])
        t["seat_usd"] += (price or 0) * a.days / 30
    with open(os.path.join(a.out, "ai_coding_summary.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["team", "active_devs", "seats", "seats_unused_30d", "seat_usd_computed", "usage_usd", "total_usd", "usd_per_active_dev", "usage_basis"])
        for name, t in sorted(s.items(), key=lambda kv: -(kv[1]["usage_usd"] + kv[1]["seat_usd"])):
            tot = t["usage_usd"] + t["seat_usd"]
            n = len(t["active"])
            w.writerow([name, n, t["seats"], t["unused"], round(t["seat_usd"], 2), round(t["usage_usd"], 2), round(tot, 2),
                        round(tot / n, 2) if n else "", "includes estimates" if t["est"] else "measured"])
    if missing:
        notes.append(f"no seat price for {sorted(missing)}: seat cost counted as 0. Pass --seat-price tool=USD.")
    small = [k for k, v in s.items() if 0 < len(v["active"]) < 5 and not k.startswith("(")]
    if small:
        notes.append(f"teams under 5 active devs ({', '.join(sorted(small))}): merge before sharing, figures identify individuals.")
    print(f"Window {start}..{end} ({a.days} days). Wrote {len(rows)} rows and {len(s)} team lines to {a.out}/")
    for n in notes:
        print("NOTE:", n)


if __name__ == "__main__":
    sys.exit(main())
