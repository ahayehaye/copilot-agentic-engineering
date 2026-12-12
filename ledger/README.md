# Ticket Ledger

The Ticket Ledger is a local ticketing + research + memory workspace for
software and systems work. It is a generated artifact: the source repo is the
scaffolding, and a deployed workspace is the content. Work content here is
unversioned by any remote; the local git repository is the backstop.

## Layout

| Partition | What it holds |
|-----------|--------------|
| `tickets/` | Work, in namespaces (e.g. `engineering/`, `research/`). Each namespace has its own `INDEX.md` and number space. |
| `research/` | The research library: cited, sourced, dated, living entries. Distinct from the `research` ticket namespace. |
| `memories/` | Dated, typed entries — events (milestones) and states (current truths). The index is the read-first entry point. |
| `skills/` | The workspace's skills (`remember`, `daily-triage`), deployed into `.agents/skills/` so Copilot picks them up. |
| `agents/` | The `ticket-ledger` agent, deployed into `.github/agents/` as a Copilot project-level agent. |
| `docs/` | Getting started, day-to-day workflows, and the agent docs (`docs/agents/`). |

## Manager lifecycle

The workspace is maintained by `ledger-manager.sh` (in the source repo):

- **`deploy <target>`** — seed a fresh directory from the skeleton.
- **`upgrade <target>`** — reconcile an existing target: install-if-missing,
  drift warnings.
- **`status <target>`** — report marker provenance, per-file state, and skill
  checks.

The manifest (`manifest.json`) is the clobber protection: a manifest file
present in the target is never overwritten — install-if-missing plus a drift
warning, with `--reinstall` the only adoption path (timestamped backup, then
replace). Files not in the manifest — all user content — are never touched by
any command.

## Further reading

- **Glossary** — the shared vocabulary lives in [`CONTEXT.md`](CONTEXT.md).
- **ADRs** — recorded design decisions live in the source repo's `docs/adr/` (not installed into deployed ledgers).
- **Day-to-day** — [`docs/getting-started.md`](docs/getting-started.md) and
  [`docs/workflows.md`](docs/workflows.md).
