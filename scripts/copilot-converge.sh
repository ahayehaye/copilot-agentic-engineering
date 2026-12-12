#!/usr/bin/env bash
# copilot-converge.sh — Manifest-gated copilot CLI converge.
#
# Reads the pinned version + sha256 from copilot/manifest.json, compares
# against the installed version, and installs on mismatch. Fail-closed:
# no sha256 pin means no install.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="${SCRIPT_DIR}/../copilot/manifest.json"
COPILOT_TARBALL="copilot-linux-x64.tar.gz"
COPILOT_RELEASE_BASE="https://github.com/github/copilot-cli/releases/download"
COPILOT_INSTALL_TARGET="/usr/local/bin/copilot"

# Colors
BOLD='\033[1m'; RED='\033[0;31m'; GREEN='\033[0;32m'
YELLOW='\033[0;33m'; CYAN='\033[0;36m'; BLUE='\033[0;34m'; RESET='\033[0m'

sha256_of() { sha256sum "$1" | awk '{print $1}'; }

# The bare numeric version a copilot binary reports ("GitHub Copilot CLI
# 1.0.124." → 1.0.124), which is what the pin ("v1.0.124") compares against.
# Empty when the binary is absent or prints nothing.
copilot_version_of() {
  local raw="$1"
  if [[ -z "$raw" ]]; then
    printf '%s\n' ""
  else
    printf '%s\n' "$raw" | grep -oE '[0-9]+(\.[0-9]+)*' | head -1 || true
  fi
}

# The installed version, from the binary on PATH. Empty when not installed.
get_copilot_installed_version() {
  local raw=""
  if command -v copilot >/dev/null 2>&1; then
    raw="$(copilot --version 2>/dev/null | head -1 || true)"
  fi
  copilot_version_of "$raw"
}

# Download the pinned release tarball and verify it against the declared pin
# before anything is installed (the caller installs the verified file and
# removes the temp dir). Echoes the tarball path on success; removes the temp
# dir on failure. Diagnostics go to stderr.
fetch_and_verify_copilot() {
  local version="$1" expected_sha="$2"
  local dir tarball actual

  # Fail closed: this is the highest-privilege install path (sudo into
  # root-owned /usr/local/bin) with no secondary integrity check — the npm
  # paths degrade on a missing pin, but the copilot path has no npm registry
  # integrity metadata to lean on. No declared sha256 pin means no verification
  # at all, so the install is refused (mirrors the version guard pattern).
  if [[ -z "$expected_sha" ]]; then
    echo -e "  ${RED}✗${RESET} copilot ${CYAN}$version${RESET}: no sha256 pin in manifest — refusing to install without verification" >&2
    return 1
  fi

  dir="$(mktemp -d "${TMPDIR:-/tmp}/copilot-pin.XXXXXX")"
  tarball="${dir}/${COPILOT_TARBALL}"

  if ! curl -fsSL -o "$tarball" \
      "${COPILOT_RELEASE_BASE}/${version}/${COPILOT_TARBALL}"; then
    echo -e "  ${RED}✗${RESET} copilot ${CYAN}$version${RESET}: download failed" >&2
    rm -rf "$dir"
    return 1
  fi

  actual="$(sha256_of "$tarball")"
  if [[ "$actual" != "$expected_sha" ]]; then
    echo -e "  ${RED}✗${RESET} copilot ${CYAN}$version${RESET}: sha256 mismatch" >&2
    echo -e "    declared: ${CYAN}$expected_sha${RESET}" >&2
    echo -e "    actual:   ${CYAN}$actual${RESET}" >&2
    rm -rf "$dir"
    return 1
  fi

  echo -e "  ${GREEN}✓${RESET} copilot ${CYAN}$version${RESET} tarball sha256 verified (${CYAN}${actual:0:12}${RESET}…)" >&2
  echo "$tarball"
  return 0
}

# ─── Main ─────────────────────────────────────────────────────────────────────

echo -e "${BOLD}── copilot converge ──${RESET}"

if [[ ! -f "$MANIFEST" ]]; then
  echo -e "${RED}✗${RESET} Manifest not found: $MANIFEST" >&2
  exit 1
fi

pinned_version="$(jq -r '.version // empty' "$MANIFEST")"
pinned_sha="$(jq -r '.sha256 // empty' "$MANIFEST")"

if [[ -z "$pinned_version" ]]; then
  echo -e "  ${YELLOW}No version in $MANIFEST — skipping${RESET}"
  exit 0
fi

current_version="$(get_copilot_installed_version)"
if [[ -n "$current_version" ]]; then
  echo -e "  copilot CLI installed: ${CYAN}$current_version${RESET}"
else
  echo -e "  copilot CLI installed: ${CYAN}none${RESET}"
fi

# Converge: install only when the installed version differs from the pin.
if [[ -n "$current_version" && "$current_version" == "${pinned_version#v}" ]]; then
  echo -e "  ${GREEN}✓${RESET} copilot CLI ${CYAN}$pinned_version${RESET} matches the manifest pin — nothing to do"
  exit 0
fi

state="installed ${current_version}"
[[ -z "$current_version" ]] && state="not installed"
echo -e "${YELLOW}→${RESET} Installing pinned copilot ${CYAN}$pinned_version${RESET} ($state)"

tarball="$(fetch_and_verify_copilot "$pinned_version" "$pinned_sha")" || exit 1

# Extract the binary out of the verified tarball and install it over the
# root-owned target (`install -m 0755` sets the mode explicitly and writes
# a fresh inode, so the copy never overwrites a binary in place).
dir="${tarball%/*}"
if ! tar -xzf "$tarball" -C "$dir" copilot; then
  echo -e "  ${RED}✗${RESET} copilot ${CYAN}$pinned_version${RESET}: extraction failed"
  rm -rf "$dir"
  exit 1
fi
extracted="${dir}/copilot"

if ! sudo install -m 0755 "$extracted" "$COPILOT_INSTALL_TARGET"; then
  echo -e "  ${RED}✗${RESET} copilot ${CYAN}$pinned_version${RESET}: install to $COPILOT_INSTALL_TARGET failed"
  rm -rf "$dir"
  exit 1
fi
rm -rf "$dir"

# Report what the installed binary itself says — read from the target, not
# from PATH: on the host a ~/.local/bin copy shadows /usr/local/bin, and
# the converge targeted the install target either way.
new_version="$(copilot_version_of "$("$COPILOT_INSTALL_TARGET" --version 2>/dev/null | head -1 || true)")"
echo -e "  ${GREEN}✓${RESET} copilot CLI installed: ${CYAN}${current_version:-none}${RESET} → ${CYAN}${new_version:-$pinned_version}${RESET} ($COPILOT_INSTALL_TARGET)"
