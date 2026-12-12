# ADR-0025: Pointer, Not Deploy-Manager

**Date**: 2026-12-07
**Status**: Accepted

## Context

The Shell Activation Seam ships the machinery in one central copy
(`scripts/activate`), and consumers install it per machine. Two ways to get
a repo onto the central copy were on the table: the **pointer** — a thin
`.local/activate` shim that sources the central copy, replacing the tracked
baseline at the same path — and the **deploy-manager** — a script that
prepares repos to receive the benefits: installs shims, validates values,
manages the cutover.

The pointer has a working precedent: an eight-line launcher script in
`~/.local/bin` that sets the project-dir value and execs the central
machinery. The deploy-manager alternative was designed in full and
rejected in favour of the pointer; the rejected name survived as a
concept — `devcontainers-manager.sh` — which reads as a repo-
preparation manager surviving the rejection.

The full-repo grep settled the reading: `devcontainers-manager.sh` appears
nowhere but this ADR — in the record of the *rejected* option — and no
script of that name exists anywhere in the repo. The rejected option's own
parenthetical — "not the deploy mechanism" — is what makes the
verification reading the settled one. "Prepare repos to receive the
benefits" is the bootstrap sequence: manual steps whose automation is
explicitly deferred.

## Decision

**The pointer shape wins; the manager is later.**

- The shim is a one-line `source` of the central copy — a pointer, not a
  copy, not a re-sync. Updates land in the central copy and every shim-user
  gets them without a manager.
- The shim replaces the baseline at the same path (`.local/activate`); it
  does not sit beside it.
- The shim resolves only through the entry point: it reads the
  `AGENTIC_PROJECT_DIR` value the values file sets before sourcing it, so
  sourcing the shim directly yields an empty path. The values file is the
  entry point, not the shim.
- `AGENTIC_PROJECT_DIR` is a per-machine value in the values file — not
  hardcoded in the shim (breaks off-share), not a new file (fragments the
  seam).
- The bootstrap sequence (scaffold curated home → manager installs → model
  values) is documented as **manual steps**, and the future automation — a
  provisioning manager, or a `wizard`-skill provisioning step — is named in
  one line in the convention doc, so a later ticket inherits documented
  intent instead of reconstructing it.
- The rejected deploy-manager survives only as the **verification role**:
  "confirm the shim resolves." No script is written; the concept is named.
  A repo-preparation manager, if ever written, is a later ticket that
  consumes the convention — it does not define it.

## Considered Options

- **Deploy-manager (a).** A script that prepares repos to receive the
  benefits — installs shims, validates values, owns the cutover. Rejected
  for this ticket: the sequence is already documented as manual with
  automation explicitly deferred; a manager that installs shims and
  validates values *is* the rejected deploy-manager returning under a new
  name; and a fifth piece trips the re-slice trigger. The bars it clears —
  hard-to-reverse once shims exist on every machine, surprising without the
  launcher precedent, a real trade-off — are why the *pointer* is recorded
  here, not why the manager was chosen.
- **Copy/re-sync.** Each repo keeps its own copy of the machinery and syncs
  it by hand. Rejected: N repos, N copies, N chances to drift — the exact
  failure the replace-not-patch design exists to prevent, in a second
  costume.
- **Pointer (b).** Chosen — one central copy, one line per machine, the
  launcher-script precedent, and the verification concept surviving as
  "confirm the shim resolves."

## Consequences

- **Positive**: A fix lands once in `scripts/activate`; every shim-user
  gets it. No per-repo copy to re-sync.
- **Positive**: The baseline is the floor and the shim the ceiling — the
  convention degrades gracefully for a developer who never installs a shim.
- **Positive**: The rejected alternative is recorded by name, with the
  verification role it survives as, so the concept does not have to be
  reconstructed from a grep.
- **Negative**: The shim is a bare pointer with no enforcing manager — a
  wrong `AGENTIC_PROJECT_DIR` fails at source time with an empty path
  rather than a validation error. The convention doc's manual steps and the
  soft checks carry the weight a manager would.
- **Neutral**: No manager script exists yet; the bootstrap-verification
  concept is named, not built. A later ticket inherits it.
