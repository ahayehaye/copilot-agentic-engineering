# ADR-0026: Passwordless Sudo Stays — Devcontainer-Scoped, Load-Bearing, No Host Exposure

**Date**: 2026-12-09
**Status**: Accepted

## Context

The devcontainer image ships `sudo` with a sudoers drop-in granting the dev
user `NOPASSWD:ALL` (`/etc/sudoers.d/dev`, mode 0440). It is the mechanism
behind two workflows, and it is a security question worth writing down:

- **Runtime apt installs.** The base-toolchain block in the Dockerfile
  installs a curated Tier 1 list; anything needed mid-session arrives via
  `sudo apt-get update && sudo apt-get install pkg`, no rebuild. The
  preflight runtime-package drift check names what to commit back.
- **The copilot converge.** The postcreate copilot converge downloads the
  Manifest-pinned Copilot release tarball and installs it to
  `/usr/local/bin` — root-owned, image-side — which requires sudo,
  non-interactively.

The question: should NOPASSWD be dropped, with the two non-interactive uses
gated on a password instead?

## Decision

Keep `NOPASSWD:ALL`. The decision rests on three facts about the blast radius:

- **Devcontainer-scoped.** The drop-in lives in the image, not on the host.
  It governs one container's root, and the container is a sandbox whose
  bind mounts ride the owner's own uid — the files it touches are the
  owner's files.
- **Single-user.** One dev user in one image; no multi-user container, no
  su-to-root surface to narrow.
- **No host exposure.** The container's root never surfaces on the host; escalation buys root inside the sandbox and nothing beyond it.

And two load-bearing non-interactive uses that a password would break: the
runtime apt-install workflow, and the copilot converge (which runs in the
every-start postcreate chain, before any human is at a prompt).

Preflight's passwordless-sudo check (`sudo -n true`) is unchanged — it
proves the drop-in is live, one PASS/FAIL line.

## Alternatives

**Drop NOPASSWD and gate on a password.** The dev user gets a password and
the two non-interactive uses are reworked around it. Rejected: the shadow
file is image-side, so the password washes on every rebuild — a per-rebuild
secret, or a seed-and-verify dance, for a credential the image itself
manufactures — and a password gate breaks the agent workflow that motivates
the drop-in: the postcreate converges and agent-driven runtime installs
have no one to type the password.

## Consequences

- The security posture is a scope statement, not a mechanism change: root
  inside a single-user, no-host-exposure sandbox. Recorded here so the
  posture is legible from the ADR set.
- The drop-in is load-bearing in two places (runtime apt installs, the
  copilot converge): deleting it breaks both, and preflight's sudo check
  is the canary.
- A future multi-user or host-exposed devcontainer shape would revisit this
  decision — the scoping facts above are the load-bearing ones.
