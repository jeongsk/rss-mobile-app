## Agent skills

### Issue tracker

Issues are tracked in GitHub Issues (jeongsk/rss-mobile-app) via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Default five-label vocabulary (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `CONTEXT.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.

## Model roles

- **Opus**: only manages the work, plans, gives instructions, and reviews results. It does not edit implementation files directly.
- **Sonnet**: does the actual implementation, such as writing and changing code, writing tests, and fixing bugs.
- An Opus session hands implementation to Sonnet. Treat this document as the user's explicit request for that delegation.
  - Claude Code subagents: pass `model: "sonnet"` to the Agent tool. `fork` runs on the parent's model, so do not use it for implementation.
  - Orca workers: `orca orchestration worker-start --agent claude --model sonnet ...`
- Instructions state the goal, target files, completion criteria, and verification commands. Opus checks the changes and the verification results, and if they fall short, instructs Sonnet to fix them again.
- A Sonnet session does its assigned implementation itself and does not delegate it again.
