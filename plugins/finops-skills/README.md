# Open-source FinOps skills

Five agent skills (`SKILL.md` format) that run on your own billing data with read-only access. No Costory account needed. MIT licensed.

- [cost-allocation-audit](./skills/cost-allocation-audit): who owns your cloud spend, tag coverage by spend, draft ownership rules and their residual.
- [cloud-bill-jump](./skills/cloud-bill-jump): why the AWS or GCP bill went up, down to the resource and the day it started.
- [bigquery-cost-audit](./skills/bigquery-cost-audit): four INFORMATION_SCHEMA checks for BigQuery waste, ranked by monthly impact.
- [llm-cost-allocation](./skills/llm-cost-allocation): Anthropic and OpenAI API spend per team, key, workspace or project, reconciled with the provider total.
- [ai-coding-spend-per-developer](./skills/ai-coding-spend-per-developer): Claude Code, Cursor, GitHub Copilot and Codex spend and adoption per team.

Install this set:

```bash
npx skills add https://github.com/costory-io/finops-skills/tree/main/plugins/finops-skills
```

See the [repository README](../../README.md) for the other install options and for the Costory MCP skills.
