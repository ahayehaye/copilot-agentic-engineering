# Shell Activation

The Shell Activation Seam: the convention that makes a repo's terminal know
things — the virtualenv resolves from a declared value, the prompt shows the
project name and the current git branch on two lines, tab completion loads,
history is per-project, and the site-wide defaults layer applies whatever the
machine set. It works in the devcontainer, WSL, bare Linux, and Git Bash
alike — it is a shell-layer convention, not a devcontainer one. The
devcontainer is one consumer of it (the provisioning side is
[devcontainer/README.md](../devcontainer/README.md)).

**The central machinery: `scripts/activate`.** The one copy of the machinery,
in the scripts directory with no extension — no extension means "it's a
script," and a devcontainer-prefixed name would overclaim machinery that
works everywhere below. Baseline-versus-shim is unintelligible without naming
it, so it is named here, up front.

## The two artifacts

A repo's terminal is configured by **two artifacts**, and the split is the
whole convention:

| Artifact | What it is | Who edits it |
|----------|-----------|--------------|
| **Machinery** | The central `scripts/activate` — the logic: venv resolution, prompt, completion, history, the layering, the soft checks | The source repo only (replaceable, never patched) |
| **Values** | The per-repo `.local/activate.env` — the machine-specific paths and the model values, plus the one load-bearing hook that sources the machinery | Every machine, per repo (gitignored) |

The entry point is the values file: the terminal profile / shell rc sources
`.local/activate.env`, which sets the project values and sources the machinery
through the hook. The hook is load-bearing — the entry point is unchanged
from before the seam, which is the point:

```bash
source "$(dirname "${BASH_SOURCE[0]}")/activate"
```

The values file is **the user's** (overwritable, gitignored, per-machine);
the machinery is **replaceable** — a fix lands once in the central copy and
every shim-user gets it. Anti-drift: two artifacts, replace-not-patch.
Anti-rigid-hierarchy: no cascade — each project cuts over independently.

## Baseline versus shim

- **The baseline** is the tracked, self-contained pair a repo ships in
  `devcontainer/samples/` — the values sample plus a copy of the machinery
  riding alongside when a repo ships the baseline. The
  isolated-developer case: zero dependency on the source repo, adopt the
  convention and get a working environment. The baseline is the **floor**.
- **The shim** is the opt-in thin `.local/activate` that points back at the
  central `scripts/activate` — a one-line `source` of the central copy, like
  a launcher shim in the user's `~/.local/bin` pointing at the central
  script. The shim is the **ceiling**: updates land without re-syncing.

The shim **replaces the baseline at the same path** — it does not sit beside
it. One file, two shapes; you expect exactly one `.local/activate`.

The shim resolves **only through the entry point**, because it reads the
`AGENTIC_PROJECT_DIR` value the values file sets before sourcing it. Sourcing
the shim directly yields an empty path — the obvious mistake is wiring it from
the shell rc, and this is why the values file is the entry point, not the
shim.

The copyable shape:
[devcontainer/samples/activate.env.sample](../devcontainer/samples/activate.env.sample) —
the baseline-shape values file with the per-OS VENV_DIR case (PROJECTS
resolves positionally), the load-bearing hook, and the model pair as
commented placeholders. It also carries `AGENTIC_PROJECT_DIR` — the
per-machine value the shim resolves the central machinery through — and the
commented `MODEL_SERVER_URL` pair, making this file the discoverability home
for the model values: the soft check's note points here, and the file itself
spells out what the seam expects.

## The three-layer environment

Values resolve from three layers. The **precedence** order:

1. **Project values** — set in the repo's `.local/activate.env`
2. **Site-wide** — `$HOME/.activate_env_defaults` (per-machine, in the
   curated home; the scaffold seeds a minimal file — its shape is shown
   below)
3. **Machinery defaults** — whatever `scripts/activate` resolves

The **sourcing** order differs, and conflating the two produces a backwards
implementation:

1. The values file (the entry point) sets the project values, then sources
   the machinery through the load-bearing hook.
2. The machinery sources the site-wide layer **at its top** — the guarded
   source line lives in the machinery, not the values file, so every repo
   gets the layer without carrying its own. A values file that carries its
   own source line fails silently when one repo forgets it.
3. The soft checks run **last**, after all three layers, so a value set at
   any layer suppresses the note.

The site-wide file's contract is **set-if-unset**, not plain `export` — the
idiom is the discipline that replaces mechanism:

```bash
# ~/.activate_env_defaults (per-machine, hand-filled)
: "${MODEL_SERVER_URL:=https://<your-model-endpoint>}"
# export MODEL_API_KEY="<your-key>"
```

The shape block above is a **typical fill**, not the seed's contents — the
scaffold (`devcontainer-manager.sh scaffold`) seeds a minimal file (the
set-if-unset idiom commented, one example pair), and you edit it in place.
No conflict with the per-repo values file: the site-wide layer and the
values file are different layers of the same precedence order.

With a plain `export` in the site-wide file, the site-wide value destroys
the project's value even though the machinery sources the layer last. With
the set-if-unset idiom, the project value wins when the project sets it, and
the site-wide value wins when it does not. An absent file is skipped
silently — its absence is not an error.

## The venv contract

`VENV_DIR` is a value in the values file — per-OS via the `uname` case
(Windows keeps the in-repo `.venv`; Linux uses the in-project `.local/venv`,
gitignored and persisting across container rebuilds). Relative values resolve
against the project root; absolute values are used as-is (a venv on native
disk is expressible for the performance-sensitive case). Three states:

- **unset** — a one-line note; the venv logic is skipped (disabled, not
  broken)
- **set + present** — sourced silently (the happy path)
- **set + missing** — a warning plus the exact one-time creation recipe:

```bash
python3 -m venv "$VENV_PATH" && "$VENV_PATH/bin/pip" install poetry \
  && . "$VENV_PATH/bin/activate" && cp devcontainer/samples/poetry.toml . && poetry install
```

**The per-OS `case` speaks to the operating system, not the environment.**
The `uname` case discriminates Windows from Unix; it knows nothing about
how the tree is reached. A tree reached by two paths on one OS (the same
checkout at a host path and a share path, say) is *one clone per machine*,
not a path-based discriminator — the case would not cover it, and the
answer is one clone per machine, not a new case arm.

The machinery **validates and sources — it does NOT create**
(convenience-not-requirement). The recipe is the onboarding doc: it sources
the venv before the package manager installs (poetry installs into the venv
only when that venv is sourced — `VIRTUAL_ENV` set — or it drops dependencies
into its managed cache venv), and it copies the sample config (the
`always-copy = true` setting avoids cross-filesystem symlinks). Auto-create,
auto-install, staleness stamping, and package-manager detection were designed
in full and deliberately dropped.

## The project-dir value

`AGENTIC_PROJECT_DIR` is a per-machine value in the values file: the clone of
the source repo on this machine. The shim resolves the central machinery
through it. Not hardcoded in the shim (breaks off-share); not a new file
(fragments the seam). The machinery's soft check notes its absence — the
new-machine case, explained rather than mysterious.

The machinery writes per-project shell history under `.local/` (as it does the
values file), so the adopting repo's gitignore must cover `.local/` — an
uncovered `.local/` turns the history file into a committable one.

## Installing the shim (manual steps)

The shim is per-machine and gitignored — wiring it is a per-machine action,
not a PR. Manual steps:

1. Confirm the source repo is cloned on this machine and note its path.
2. Set `AGENTIC_PROJECT_DIR` to that path in the repo's
   `.local/activate.env` (it is the value the shim resolves through).
3. Replace the repo's `.local/activate` (the baseline) with the thin shim —
   one line, `source "$AGENTIC_PROJECT_DIR/scripts/activate"` — replacing,
   not sitting beside, the baseline.
4. Wire the entry point in the terminal profile / shell rc if it is not
   already there: `source <repo>/.local/activate.env`.
5. Confirm the shim resolves: source the values file and check that the
   central machinery's behavior lands (the prompt, the venv, the completion).

The future automation is named in one line: a provisioning manager (or a
`wizard`-skill provisioning step) that installs shims and validates values —
a later ticket inherits this documented intent instead of reconstructing it.
The devcontainer side of that automation exists —
`scripts/devcontainer-manager.sh` (the scaffold + status manager for the
curated home); the shim-install manager is still unwritten. The concept
survives as verification ("confirm the shim resolves"), not as the deploy
mechanism.

**Where the mount sources live.** Not here. The curated home's host-side
path — the `/home/dev` mount source — is a scaffold input:
`devcontainer-manager.sh scaffold --home-mount <src>` takes it as a flag
and writes it into the generated `devcontainer.json` (gitignored;
`devcontainer.json.sample` is the committed template). There is no env var
and no `.env` file. The two per-machine mechanisms are distinct and must
not be confused: `AGENTIC_PROJECT_DIR` is a value in the repo's values
file (where the clone lives on this machine); the mount sources are host
paths the scaffold instantiates into the devcontainer config (where the
repos dir and the curated home live on this machine). See the devcontainer
README's persistence section.

## Soft checks

The machinery prints advisory, one-line notes at source time — a value set at
any layer suppresses the note:

- `MODEL_SERVER_URL` unset — set it in `.local/activate.env` or in the
  site-wide defaults file
- `AGENTIC_PROJECT_DIR` unset — the shim resolves through it; set it in
  `.local/activate.env` on this machine

The soft checks run last, after all three environment layers. They are
advisory — the machine still works with the note printing.

## See also

- [devcontainer/README.md](../devcontainer/README.md) — the provisioning
  side: the seed-and-verify pattern, the mount-source rule, the bootstrap
  sequence, the postcreate wiring
- [scripts/activate](../scripts/activate) — the central machinery
- [CONTEXT.md](../CONTEXT.md) — the Shell Activation Seam and Bootstrap
  Marker glossary entries
- [ADR-0025](adr/0025-pointer-not-deploy-manager.md) — pointer, not
  deploy-manager
