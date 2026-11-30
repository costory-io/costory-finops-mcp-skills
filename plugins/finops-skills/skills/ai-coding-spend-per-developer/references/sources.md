# Sources

All accessed 2026-11-30. Each line says what the page confirmed for this skill.

## Anthropic
- https://platform.claude.com/docs/en/manage-claude/claude-code-analytics-api : `GET /v1/organizations/usage_report/claude_code`, `starting_at` (single UTC day), `limit` (max 1000), `page` cursor, `has_more`/`next_page`; headers `x-api-key` and `anthropic-version` (example `2026-10-21`); record fields (`actor.email_address` / `api_key_name`, `core_metrics`, `tool_actions`, `model_breakdown[].estimated_cost.amount` in cents USD); several records per actor per day; about 1 hour freshness; no stated deletion period; free; not available on claude.ai Team plan; subscription (Pro, Max, Team, Enterprise) usage NOT included.
- https://platform.claude.com/docs/en/manage-claude/analytics-api : two APIs and key types; Claude Enterprise Analytics API under `/v1/organizations/analytics/`, Analytics API key with `read:analytics` created by the primary owner; per-user Claude Code activity; cost endpoints for usage-based Enterprise plans only; data from 2026-01-01; about 1 day lag; amounts are decimal strings in cents; 60 requests/min per org; Bedrock Claude Code not included.
- https://claude.com/pricing : Team standard $20 annual / $25 monthly, premium $100 / $125; Enterprise $20 seat, annual, 20 seat minimum, "Seat price + usage at API rates".

## Cursor
- https://cursor.com/docs/account/teams/admin-api : base `https://api.cursor.com`, Basic auth with key as username; `GET /teams/members` (`teamMembers[]`, `email`, `role`, `isRemoved`); `POST /teams/daily-usage-data` (epoch ms, 30-day max, `isActive` only with pagination, request counts are raw events); `POST /teams/filtered-usage-events` (`usageEvents[]`, `timestamp` epoch ms string, `userEmail`, `model`, `kind`, `isChargeable`, `chargedCents`, `tokenUsage`; pageSize max 1000; `pagination.hasNextPage`); `POST /teams/spend` (current cycle only, `spendCents` on-demand only, `overallSpendCents`); rate limits 20/min daily usage, 60/min usage events.
- https://cursor.com/pricing : Teams "$30+/user/month"; third-party models beyond included usage at API list price.

## GitHub Copilot
- https://docs.github.com/en/rest/copilot/copilot-user-management : `GET /orgs/{org}/copilot/billing/seats` (per_page max 100, `assignee` with `login` and nullable `email`, `plan_type`, `last_activity_at`, `last_activity_editor`, `pending_cancellation_date`, `created_at`); IDE activity requires telemetry; `GET /orgs/{org}/copilot/billing` `seat_breakdown`; scopes `manage_billing:copilot` or `read:org`; org owners only.
- https://docs.github.com/en/rest/copilot/copilot-usage-metrics : `users-1-day?day=` and `users-28-day/latest` return signed `download_links`; daily data from 2025-10-10, up to 1 year; `read:org`; usage metrics policy must be enabled.
- https://docs.github.com/en/enterprise-cloud@latest/copilot/reference/copilot-usage-metrics/example-schema : per-user report fields (`user_login`, `day`, `user_initiated_interaction_count`, `used_agent`, `used_chat`, `totals_by_model_feature`, `ai_credits_used`); no email field.
- https://github.blog/changelog/2026-01-29-closing-down-notice-of-legacy-copilot-metrics-apis/ : legacy Copilot Metrics API sunset 2026-04-02; engagement and direct data access APIs 2026-03-02.
- https://github.blog/changelog/2026/04/27/github-copilot-is-moving-to-usage-based-billing/ : usage-based billing from 2026-06-01; Business $19, Enterprise $39 per user per month, each including the same amount in AI credits; pooled.
- https://docs.github.com/en/copilot/concepts/billing/usage-based-billing-for-organizations-and-enterprises : 1,900 / 3,900 credits per user per month, 1 credit = $0.01, pooled per billing entity, monthly reset, completions and next edit suggestions not metered, overage on by default, budgets.
- https://docs.github.com/en/rest/billing/usage : `GET /organizations/{org}/settings/billing/ai_credit/usage` and `premium_request/usage` (`year`, `month`, `day`, `user`, `model`, `product`; `usageItems` with `netAmount` etc.; 24 months); `X-GitHub-Api-Version: 2026-03-10`.
- https://docs.github.com/en/billing/reference/billing-reports : AI usage report (31 days max) with per-user rows (`date`, `model`, `username`, `quantity`, `net_amount`); the web report is one per-user source; REST `ai_credit/usage` with the `user` filter is the other (rechecked 2026-11-30: `user` parameter, `grossAmount`, `discountAmount`, `netAmount`, organization admin, fine-grained token Organization Administration read).

## OpenAI Codex
- https://learn.chatgpt.com/docs/pricing : Codex included in Free, Go, Plus, Pro, Business, Edu, Enterprise; Business $20 annual / $25 monthly; extend with ChatGPT credits; credit price depends on plan or agreement; API-key Codex billed at API pricing, separate from ChatGPT allowance.
- https://learn.chatgpt.com/docs/enterprise/governance : Analytics API for aggregated Codex reporting, details in the chatgpt.com admin API reference (not read); workspace credit controls do not govern Platform API billing.
- https://developers.openai.com/api/reference/resources/organization/subresources/audit_logs/subresources/usage : `GET /organization/costs` (admin key, `1d` buckets, group_by `project_id`, `user_id`, `line_item`, `api_key_id`, `api_source`, no `model`); `GET /organization/usage/completions` group_by includes `model`.
- Third-party integration docs (DX, Langfuse, Worklytics, found by search, not authoritative): Codex Enterprise Analytics API scope `codex.enterprise.analytics.read`, granted via OpenAI support; plan availability reported inconsistently.

- https://platform.claude.com/docs/en/manage-claude/usage-cost-analytics-api (rechecked 2026-11-30): FAQ "per-user cost for Claude Code" = `products[]=claude_code&group_by[]=actor` on `/v1/organizations/analytics/cost`; `actor_types[]=user_actor`; same endpoints for Console and Enterprise; banner: Admin API not available on the claude.ai Team plan.
- https://cursor.com/docs/account/teams/admin-api (rechecked 2026-11-30): example event `kind: Included in Business`, `isChargeable: false`, `chargedCents: 8`; `chargedCents` includes the Cursor Token Rate; `kind: Credit` events have `chargedCents: 0`; `GET /v2/teams/billing-items` (usage events, credits, adjustments; 60/min).

## Not verified (marked "(verify)" in SKILL.md)
- Codex Enterprise Analytics API paths, fields, plan availability.
- Resolved 2026-11-30: per-user Claude Code cost path (`analytics/cost` with `products[]=claude_code&group_by[]=actor`). Per-user activity paths on Enterprise not read.
- Resolved 2026-11-30: Cursor included events are `isChargeable: false` in the documented example. Still worth one check on real data.
- GitHub SAML `externalIdentities` login to email mapping for a given org setup.
- Codex credit to dollar conversion on ChatGPT plans.

- https://code.claude.com/docs/en/monitoring-usage (accessed 2026-11-30): OTel enablement (`CLAUDE_CODE_ENABLE_TELEMETRY`, `OTEL_METRICS_EXPORTER`), metric names incl. `claude_code.cost.usage` (USD) and `claude_code.token.usage`, standard attributes `user.email`, `organization.id`, `OTEL_RESOURCE_ATTRIBUTES` custom keys, managed-settings rollout, prompts redacted unless `OTEL_LOG_USER_PROMPTS`.
