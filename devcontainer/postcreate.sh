#!/usr/bin/env bash
# devcontainer/postcreate.sh — the postCreateCommand chain, formalized.
#
# The wiring points at this script (postCreateCommand:
# `bash devcontainer/postcreate.sh`); the script carries what the inline
# chain carried. "What runs when" is legible in one file:
#
#   every-start block  — git safe-directory, the seed-and-verify lines,
#                        preflight, the copilot converge.
#                        Unconditional: a rebuild freshens the curated
#                        home.
#   marker-gated block — the skills deploy, once per curated home,
#                        behind the bootstrap marker.
#
# Two markers, two cadences:
#
#   .curated-home  — scaffold-seeded (host-side, pre-container), the
#                    wrong-mount catcher: verified EVERY START, so a
#                    fresh or wrong-mounted home is loud, not silently
#                    wrong. It cannot gate the installs — the scaffold
#                    seeds it before any bootstrap runs.
#   .bootstrap-done — postcreate's skills-install gate, in the curated
#                    home so it persists across rebuilds, touched AFTER
#                    the skills deploy succeeds. Skills are home-side and
#                    already persist — the gate keeps rebuilds quiet
#                    (the managers make zero network calls, all local
#                    file copies over the shared library), and the marker
#                    evidences the skills were installed. A failed skills
#                    deploy must not leave false evidence behind; a re-run
#                    is still possible: delete the marker, rebuild — the
#                    one deliberate act.
#
# $HOME is the curated home — the mount pins it. The host directory is
# bind-mounted at the whole /home/dev, so $HOME/X *is* the curated-root
# X and postcreate never needed a host-side path of its own. There is no
# var to resolve and no default to guess: the mount is the parameter, and
# $HOME is never empty, so every path derived below derives.

set -euo pipefail

BOOTSTRAP_MARKER="$HOME/.bootstrap-done"

# --- every-start block -------------------------------------------------------
# Unconditional: a rebuild freshens the curated home.

# git safe-directory: insurance for the case where the uids don't match
# (the container is a sandbox; the repos are yours).
git config --global --add safe.directory '*'

# Seed-and-verify: the curated home is the source of truth for $HOME
# artifacts; each artifact carries its own rule (see the devcontainer
# README's seed-and-verify section). Seed-if-absent and
# refresh-if-regenerated — a one-size seed would be wrong for a file that
# is meant to be regenerated.
#   ~/.kube/config  — refresh-if-regenerated (the curated copy is the
#                     source of truth); the source name is this slice's
#                     choice, pending the curated-home convention ticket.
#                     The one artifact whose two paths still differ: the
#                     curated copy sits at the home root, the live config
#                     under .kube/. The other seeded artifact, ~/.gitconfig,
#                     needs no seed at all now — under the whole-home mount
#                     the curated-root .gitconfig *is* $HOME/.gitconfig, so
#                     a seed would be a self-copy.
if [ -f "$HOME/kube-config" ] && [ -f "$HOME/.kube/config" ]; then
  cp "$HOME/kube-config" "$HOME/.kube/config"
fi

# Wrong-mount catcher: the scaffold seeds .curated-home; its absence means
# the home is fresh or wrong-mounted — loud, not silently wrong.
if [ -f "$HOME/.curated-home" ]; then
  echo "postcreate: curated home verified ($HOME)"
else
  echo "postcreate: warning: no .curated-home marker in $HOME —"
  echo "  fresh or wrong-mounted home (run the host-side scaffold)"
fi

# Preflight: a fresh build proves itself. Report, not a gate: a preflight
# failure is informational — it must not abort the rest of the every-start
# block (copilot converge, skills deploy).
if bash devcontainer/preflight.sh container; then
  echo "postcreate: preflight passed"
else
  echo "postcreate: warning: preflight reported failures (see above)"
fi

# --- copilot converge ----------------------------------------------------------
# Runs EVERY start, unconditionally, after preflight. The Copilot CLI
# is no longer in the image (the Dockerfile's `gh.io | bash` fetch is gone), so
# the pin in copilot/manifest.json is the only thing that puts it on disk:
# `scripts/copilot-converge.sh` compares `copilot --version` against the
# declared pin — no-op, no network call, on a match; on a mismatch it downloads
# the pinned release tarball, verifies its sha256 against the declared pin,
# and sudo-installs it to /usr/local/bin.
#
# Ordering is deliberate: this runs AFTER preflight, so preflight reports the
# copilot state as it is before the converge (first start: not installed — a
# report, not a gate; later starts: the pinned version), and the converge then
# makes it true.

if bash scripts/copilot-converge.sh; then
  echo "postcreate: copilot converge done"
else
  echo "postcreate: warning: copilot converge failed — run 'bash scripts/copilot-converge.sh'"
fi

# --- marker-gated block ------------------------------------------------------
# The skills deploy, once per curated home, behind the bootstrap marker.
# Skills are home-side and persist across rebuilds; re-running them buys
# nothing, so they stay gated for quiet rebuilds.

if [ -f "$BOOTSTRAP_MARKER" ]; then
  echo "postcreate: skills already installed — deploy skipped"
elif bash scripts/skill-manager.sh install-all; then
  # Touched after the skills deploy runs, and only when it succeeds: the
  # marker is evidence the skills were installed. A failed deploy must
  # not leave false evidence behind (the earlier converge's failure is
  # reported but does not gate this — the skills evidence is about
  # skills).
  # mkdir -p is redundant here ($HOME is the mount target, so it exists
  # by definition — postcreate runs inside it), but harmless: kept
  # deliberately, it makes the touch block self-sufficient against a home
  # the mount has not yet materialized.
  mkdir -p "$HOME"
  touch "$BOOTSTRAP_MARKER"
  echo "postcreate: skills deployed — marker touched ($BOOTSTRAP_MARKER)"
else
  echo "postcreate: warning: skills deploy failed — marker NOT touched (re-runs next start)"
fi
