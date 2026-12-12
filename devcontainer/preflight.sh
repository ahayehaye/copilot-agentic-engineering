#!/usr/bin/env bash
# preflight.sh — self-verifying checks for the devcontainer environment.
#
# Two modes:
#   preflight.sh host       — run on the WSL2 host: WSL2 kernel, docker
#                             installed + daemon responding, VS Code CLI,
#                             Remote - Containers extension.
#   preflight.sh container  — run inside the container: Copilot CLI present
#                             + version, Tier 1 toolchain, sudo, the skills
#                             deploy, the curated-home persistence state,
#                             reachability to the model server,
#                             runtime-package drift, and the advisory
#                             staleness report. Wired via
#                             devcontainer/postcreate.sh so a fresh build
#                             proves itself.
#
# Each check prints one PASS/FAIL line. Any FAIL -> non-zero exit.
# Informational checks print INFO lines — they inform, never gate.

set -euo pipefail

MODE="${1:-}"
overall=0

pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; overall=1; }
info() { printf 'INFO  %s\n' "$1"; }   # informational — does not affect exit

case "$MODE" in
  host)
    # 1. WSL2 kernel signature
    if uname -r | grep -q 'microsoft-standard-WSL2'; then
      pass "WSL2 kernel ($(uname -r))"
    else
      fail "WSL2 kernel ($(uname -r))"
    fi

    # 2. docker installed + daemon responding
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
      pass "docker installed + daemon responding"
    else
      fail "docker installed + daemon responding"
    fi

    # 3. VS Code CLI / WSL integration
    #    `code` is only on PATH inside the VS Code WSL terminal: it wraps the
    #    server's remote-cli/code, which needs the live WSL runtime, so it does
    #    not run from a plain SSH shell. From any other shell, fall back to the
    #    integration-presence signal: the VS Code Server is installed in $HOME
    #    (created when VS Code connects to WSL).
    if command -v code >/dev/null 2>&1 && code --version >/dev/null 2>&1; then
      pass "VS Code CLI ($(code --version 2>/dev/null | head -1))"
    elif [ -d "$HOME/.vscode-server" ]; then
      pass "VS Code WSL integration (.vscode-server present)"
    else
      fail "VS Code CLI / WSL integration"
    fi

    # 4. Remote - Containers extension
    #    Lives in the Windows VS Code (or the WSL server). Check both.
    if code --list-extensions 2>/dev/null | grep -q 'ms-vscode-remote.remote-containers'; then
      pass "Remote - Containers extension"
    elif ls /mnt/c/Users/*/.vscode/extensions 2>/dev/null | grep -q 'ms-vscode-remote.remote-containers' \
         || ls "$HOME/.vscode-server/extensions" 2>/dev/null | grep -q 'ms-vscode-remote.remote-containers'; then
      pass "Remote - Containers extension (installed)"
    else
      fail "Remote - Containers extension"
    fi
    ;;

  container)
    # Copilot CLI present + version. Not from the image any more — the
    # postcreate copilot converge installs it from the pin in
    # copilot/manifest.json, and that converge runs AFTER
    # this script in the every-start block: a first start reports FAIL here
    # (a report, not a gate) and the converge then makes it true; later
    # starts report the pinned version.
    if command -v copilot >/dev/null 2>&1 && copilot --version >/dev/null 2>&1; then
      pass "Copilot CLI ($(copilot --version 2>/dev/null | head -1))"
    else
      fail "Copilot CLI"
    fi

    # Auth state (informational only — a fresh container is unauthenticated
    # by design; `copilot login` is a one-time step per machine). The
    # container has no system keychain, so a stored login lives in
    # ~/.copilot/config.json — and ~/.copilot resolves inside the curated
    # home, which is bind-mounted at the whole /home/dev: the token
    # persists with the bind-mounted home's filesystem across rebuilds.
    if [ -n "${COPILOT_GITHUB_TOKEN:-}" ] || [ -n "${GH_TOKEN:-}" ] || [ -n "${GITHUB_TOKEN:-}" ]; then
      info "Copilot auth: token via environment variable"
    elif [ -f "$HOME/.copilot/config.json" ]; then
      info "Copilot auth: token stored (~/.copilot/config.json)"
    else
      info "Copilot auth: not signed in — run 'copilot login' (device code flow)"
    fi

    # ── Tier 1 toolchain ── one PASS/FAIL line per tool.
    for tool in git gh jq curl wget ssh python3 pip3 gcc g++ make rg fd \
                vim less man ps lsof fuser pstree strace tree htop file nc \
                zip unzip patch diff dos2unix ip ping openssl tar sudo; do
      if command -v "$tool" >/dev/null 2>&1; then
        pass "tool: $tool"
      else
        fail "tool: $tool"
      fi
    done

    # Passwordless sudo (the runtime-install workflow: sudo apt-get install
    # mid-session, no rebuild).
    if sudo -n true 2>/dev/null; then
      pass "sudo (passwordless)"
    else
      fail "sudo (passwordless)"
    fi

    # gh auth state (informational — auth is not baked in; it comes from
    # the bind-mounted curated home — ~/.config/gh resolves inside it —
    # the one-time-per-machine pattern).
    if gh auth status >/dev/null 2>&1; then
      info "gh auth: signed in"
    else
      info "gh auth: not signed in — run 'gh auth login' (the curated home persists it)"
    fi

    # Curated-home persistence — one INFO line per start. The
    # probe is the bind-mount table, not a heuristic: findmnt asks whether
    # the home target is a bind mount, so a present mount with a missing
    # marker cannot false-positive as verified. Three states: verified
    # (mount + marker), ephemeral (no mount), wrong-mounted (mount, no
    # marker). Informational only — postcreate's marker check is the one
    # FAIL source, this is the one INFO source (no double-fail).
    home_target=/home/dev
    # findmnt on the home target: fstype ext4/xfs/btrfs = the target is its
    # own (bind) mount; overlay = the container root it rides inside.
    home_fstype="$(findmnt -rn -o FSTYPE --mountpoint "$home_target" 2>/dev/null | head -1)" || home_fstype=""
    case "$home_fstype" in
      overlay|""|squashfs|ramfs)
        info "persistence: home ephemeral (no bind mount at $home_target)" ;;
      *)
        if [ -f "$home_target/.curated-home" ]; then
          info "persistence: home verified (bind mount + $home_target/.curated-home marker)"
        else
          info "persistence: home wrong-mounted (bind mount, no $home_target/.curated-home marker — run the host-side scaffold)"
        fi ;;
    esac

    # Skills deploy — one PASS/FAIL line. The postcreate marker-gated
    # block deploys them once per curated home; a fresh home with the
    # marker absent deploys on this start (this script runs BEFORE the
    # deploy in the chain), and the deploy lands them home-side.
    if [ -d "$HOME/.agents/skills" ] && [ -n "$(ls -A "$HOME/.agents/skills" 2>/dev/null)" ]; then
      pass "skills ($(ls "$HOME/.agents/skills" | wc -l) installed)"
    else
      fail "skills (run 'bash scripts/skill-manager.sh install-all')"
    fi

    # Reachability to the model server (the local-LLM path:
    # COPILOT_PROVIDER_* -> litellm). The endpoint is per-machine and
    # lives in the Shell Activation Seam: MODEL_SERVER_URL, sourced from
    # .local/activate.env or ~/.activate_env_defaults by scripts/activate.
    # Unset = skip — silently, no line: a check, not an assumption, where
    # you have one (the activation seam's unset-note is the
    # discoverability home).
    server_url="${MODEL_SERVER_URL:-}"
    if [ -n "$server_url" ]; then
      hostport="${server_url#http://}"
      hostport="${hostport%%/*}"
      if curl -s -o /dev/null --max-time 5 "$server_url/models" 2>/dev/null; then
        pass "model server reachable ($server_url)"
      elif (exec 3<>"/dev/tcp/${hostport%%:*}/${hostport##*:}") 2>/dev/null; then
        exec 3>&- 2>/dev/null
        pass "model server TCP reachable ($hostport)"
      else
        fail "model server reachable ($server_url)"
      fi
    fi

    # Runtime-package drift: packages installed at runtime via
    # sudo apt-get, not yet committed to the Dockerfile. Informational — a
    # clean baseline is the common case.
    if [ -f /var/lib/pkg-baseline ]; then
      added="$(comm -13 <(awk '{print $2}' /var/lib/pkg-baseline | sort) \
                       <(dpkg-query -W 2>/dev/null | awk '{print $2}' | sort))"
      if [ -n "$added" ]; then
        info "runtime packages (add to Dockerfile): $(echo "$added" | tr '\n' ' ')"
      else
        info "package baseline: clean (no runtime installs)"
      fi
    fi

    # ── Staleness report (advisory) ── the report card over the pin
    # refresh cadence: base-digest age against upstream and the copilot
    # CLI pin against the GitHub releases API. INFO lines
    # only — a report, never a gate: an old pin still boots and works, and
    # the report informs the refresh moment. Resilient by construction
    # (`set -euo pipefail` and all): every network/tool call is guarded, and
    # a failure degrades to an "unable to check" line, never an abort.
    repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    staleness_dockerfile="$repo_root/devcontainer/Dockerfile"

    # Base-digest age against upstream: compare the pinned digest against
    # Docker Hub's current digest for debian:trixie. The Dockerfile pins
    # the amd64 tag manifest digest, so the comparison target is the amd64
    # entry in the tag's image list (the top-level .digest is the
    # manifest-list digest — never equal to the pin). Advisory comparison —
    # a mismatch says "stale", with the upstream tag's last-push date as
    # the age; the refresh decision stays with the owner.
    pinned_digest="$(sed -n 's/^FROM debian:trixie@sha256:\(.\{1,\}\)$/[\1]/p' \
      "$staleness_dockerfile" 2>/dev/null | tr -d '[]' | head -1)" || pinned_digest=""
    if [ -z "$pinned_digest" ]; then
      info "staleness: base digest — unable to check (Dockerfile pin not found)"
    elif ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
      info "staleness: base digest — unable to check (curl/jq missing)"
    else
      tag_json="$(curl -fsSL --max-time 10 \
        'https://hub.docker.com/v2/repositories/library/debian/tags/trixie' 2>/dev/null)" || tag_json=""
      upstream_digest="$(jq -r '[.images[] | select(.architecture == "amd64") | .digest] | first // empty' <<<"$tag_json" 2>/dev/null)" || upstream_digest=""
      upstream_digest="${upstream_digest#sha256:}"   # bare hex, as the FROM pin
      pushed="$(jq -r '.tag_last_pushed // empty' <<<"$tag_json" 2>/dev/null)" || pushed=""
      if [ -z "$upstream_digest" ]; then
        info "staleness: base digest — unable to check (Docker Hub unreachable or rate-limited)"
      elif [ "$upstream_digest" = "$pinned_digest" ]; then
        info "staleness: base digest — pinned ${pinned_digest:0:8}… upstream matches (current)"
      else
        info "staleness: base digest — pinned ${pinned_digest:0:8}…, upstream ${upstream_digest:0:8}… (stale; upstream last pushed ${pushed:-unknown})"
      fi
    fi

    # Copilot CLI staleness: a GitHub release tag, not an npm package, so
    # `npm view` does not apply — the check is the GitHub releases API.
    # Advisory like the rest of the report: an unreachable API degrades to
    # the pinned-version line, never an abort.
    copilot_manifest="$repo_root/copilot/manifest.json"
    copilot_pinned="$(jq -r '.version // empty' "$copilot_manifest" 2>/dev/null)" || copilot_pinned=""
    if [ -z "$copilot_pinned" ]; then
      info "staleness: copilot — no pin in manifest, nothing to check"
    elif ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
      info "staleness: copilot — pinned $copilot_pinned, unable to check (curl/jq missing)"
    else
      copilot_latest="$(curl -fsSL --max-time 10 \
        https://api.github.com/repos/github/copilot-cli/releases/latest 2>/dev/null \
        | jq -r '.tag_name // empty' 2>/dev/null)" || copilot_latest=""
      if [ -z "$copilot_latest" ]; then
        info "staleness: copilot — pinned $copilot_pinned, unable to check (GitHub API unreachable or rate-limited)"
      elif [ "$copilot_latest" = "$copilot_pinned" ]; then
        info "staleness: copilot — pinned $copilot_pinned (current)"
      else
        info "staleness: copilot — pinned $copilot_pinned, latest $copilot_latest (stale)"
      fi
    fi
    ;;

  *)
    echo "usage: preflight.sh {host|container}" >&2
    exit 2
    ;;
esac

exit "$overall"
