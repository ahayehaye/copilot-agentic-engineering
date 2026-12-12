#!/usr/bin/env bash
#
# devcontainer-manager.sh — the config generator + curated-home scaffold
#
# Host-side manager for the devcontainer's two per-machine values. The
# config is no longer RESOLVED (no env var, no .env, no per-machine
# override template) — it is GENERATED: devcontainer.json.sample is the
# committed template, the scaffold fills in the two mount sources and
# writes the gitignored devcontainer.json.
#
#   template + instantiated fields. The per-machine delta of the whole
#   config is exactly two host-side paths — the workspace mount source
#   and the curated-home mount source. They arrive as FLAGS, not
#   positionals, so a third instantiated field later (build.args,
#   containerEnv, containerName) is a new flag, not a breaking arity
#   change for callers.
#
# No resolution layer of any kind: no env var, no .env file, no local
# override template, no repo-relative fallback. Flags in, file out.
#
# Standalone — no shared-library sourcing; the idiom follows the other
# scripts in scripts/ (header comment, set -euo pipefail, usage, command
# dispatch, banner sections, PASS/FAIL output).
#
# Usage:
#   devcontainer-manager.sh scaffold --workspace-mount <src> --home-mount <src>
#   devcontainer-manager.sh status   [--config <path>]
#   devcontainer-manager.sh --help                    Show usage
#
# Mount sources are HOST-side absolute paths, always — they are the
# values Docker substitutes into the bind mounts, so a repo-relative
# path is wrong by construction.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

DEVCONTAINER_DIR="${REPO_DIR}/devcontainer/.devcontainer"
SEED_DIR="${REPO_DIR}/devcontainer/samples/curated-home"
CONFIG_SAMPLE="${DEVCONTAINER_DIR}/devcontainer.json.sample"
CONFIG_FILE="${DEVCONTAINER_DIR}/devcontainer.json"

# The two instantiated fields — the placeholders in the sample's mount
# strings. The sample is the template; these are its only holes.
WORKSPACE_MOUNT_TOKEN="__WORKSPACE_MOUNT_SOURCE__"
HOME_MOUNT_TOKEN="__HOME_MOUNT_SOURCE__"

# The curated home's structure — the mount-source directories the single
# bind mount over /home/dev exposes.
HOME_DIRS=(.ssh .config/gh .copilot .pi/agent .agents dev .cache/pip)

# The seed files copied into the curated home root (from SEED_DIR).
SEED_FILES=(.bashrc .profile .activate_env_defaults)

usage() {
  cat <<'USAGE_EOF'
Usage: devcontainer-manager.sh <command> [options]

Commands:
  scaffold [--workspace-mount <src>] [--home-mount <src>]
           [--overwrite | --force]
         Provision the curated home and write the generated config:
           - mkdir the home root + .ssh/ .config/gh/ .copilot/
             .pi/agent/ .agents/ dev/ .cache/pip/, seed the (empty)
             .curated-home marker, copy the seed files
           - write devcontainer/.devcontainer/devcontainer.json from
             devcontainer.json.sample with both mount sources filled in
  status [--config <path>] [--home-mount <src>]
         Diagnostic gate over the generated config: config present,
         marker, mount sources, seed files — PASS/FAIL per check,
         exit 1 on any FAIL
  --help, -h                Show usage

scaffold:
  --workspace-mount <src>   host-side source for the /workspaces/vscode
                            bind mount (absolute path, always)
  --home-mount <src>        host-side source for the /home/dev bind
                            mount — the curated home (absolute, always)
  --overwrite, --force      clobber an existing generated config that
                            differs from what the sample would produce

status:
  --config <path>           generated config to read (default:
                            devcontainer/.devcontainer/devcontainer.json)
  --home-mount <src>        read the curated-home source from this flag
                            instead of the config's /home/dev mount

The sample is the source of truth; the generated config is output, not
input — a hand edit to it is overwritten on the next scaffold, and the
scaffold never writes to the sample.
USAGE_EOF
}

# ─── mount-source rendering ───────────────────────────────────────────────────
# The one place the two placeholders are known: render_config turns the
# sample's mount strings into the instantiated mounts array. Absolute
# host paths only — these are the values Docker substitutes.
#   $1 workspace mount source, $2 home mount source, $3.. optional extra
#   placeholder=value pairs (the template + growing-fields shape)
render_config() {
  local ws="$1" home="$2" line kv field value rest
  local -a fields=("WORKSPACE_MOUNT_SOURCE=${ws}" "HOME_MOUNT_SOURCE=${home}")
  shift 2
  for kv in "$@"; do
    fields+=("${kv}")
  done
  while IFS= read -r line; do
    rest="${line}"
    for kv in "${fields[@]}"; do
      field="${kv%%=*}"
      value="${kv#*=}"
      rest="${rest//"__${field}__"/${value}}"
    done
    printf '%s\n' "${rest}"
  done < "${CONFIG_SAMPLE}"
}

# ─── config diffing ───────────────────────────────────────────────────────────
# The generated file is output. When it differs from what the sample
# would produce now, say so: either the sample moved (re-scaffold to
# pick the change up) or someone edited the output (which the next
# scaffold wins over). --force / --overwrite clobbers; the default
# leaves the file and the call alone, warning.
#   $1 workspace mount source, $2 home mount source, $3 indent prefix
# Prints the differing lines; return 1 when there are any. The callers
# differ in how they present it: a bare diff under `scaffold`, an
# indented block under the warning (the indent is applied here, so the
# diff is produced once and shown once).
config_diff() {
  local ws="$1" home="$2" indent="${3:-}" rendered current
  rendered="$(render_config "${ws}" "${home}")"
  current="$(cat "${CONFIG_FILE}")"
  if [ "${rendered}" = "${current}" ]; then
    return 0
  fi
  diff --label "devcontainer.json.sample (rendered)" \
       --label "devcontainer.json (on disk)" \
       -u <(printf '%s\n' "${rendered}") <(printf '%s\n' "${current}") \
    | sed "s/^/${indent}/" || true
  return 1
}

# ─── write the generated config ───────────────────────────────────────────────
#   $1 workspace mount source, $2 home mount source, $3 force (true/false)
write_config() {
  local ws="$1" home="$2" force="$3"

  if [ ! -f "${CONFIG_SAMPLE}" ]; then
    echo "Error: config template missing: ${CONFIG_SAMPLE}" >&2
    exit 1
  fi

  if [ -f "${CONFIG_FILE}" ]; then
    # The comparison call needs only the exit status — the diff content
    # is shown once, by the display call below.
    if config_diff "${ws}" "${home}" >/dev/null; then
      echo "  devcontainer.json up to date"
      return 0
    fi
    if [ "${force}" != "true" ]; then
      echo "  warning: devcontainer.json differs from what the sample"
      echo "           would produce (sample moved, or the generated file"
      echo "           was edited by hand — it is output, not input):"
      # config_diff returns 1 by contract (diff found); the guard lives at
      # the call site so set -e does not kill the script.
      config_diff "${ws}" "${home}" "  |  " || true
      echo "  left as-is — re-run with --force to overwrite from the sample"
      return 0
    fi
    echo "  overwriting devcontainer.json from the sample (--force)"
  fi

  render_config "${ws}" "${home}" > "${CONFIG_FILE}"
  echo "  wrote devcontainer.json (both mount sources instantiated)"
}

# ─── provision the curated home ───────────────────────────────────────────────
# The host-side act that must precede container start: Docker refuses to
# start when a bind source path is missing. Creates the root + structure,
# seeds the marker and the seed files.
#   $1 curated home
provision_home() {
  local curated_home="$1"

  # The root + structure (the single bind mount over /home/dev exposes
  # them). .pi/agent/ is seeded unconditionally — the rinse strips pi's
  # tool layer, not empty directories.
  mkdir -p "${curated_home}"
  local d
  for d in "${HOME_DIRS[@]}"; do
    mkdir -p "${curated_home}/${d}"
  done
  # ssh's strictness: the .ssh dir must be 700 or its consumers warn
  # (UNPROTECTED PRIVATE KEY) / refuse. mkdir -p honours umask 022 → 755.
  # Same treatment for the credential-bearing copilot and gh config dirs —
  # the whole-home bind mount exposes them, so their permissions are ours
  # to enforce. chmod 700 is idempotent across re-scaffolds.
  chmod 700 "${curated_home}/.ssh" \
            "${curated_home}/.config/gh" \
            "${curated_home}/.copilot"

  # The .curated-home marker. NOTE (conflation guard): this is the
  # SCAFFOLD's marker, verified every start by postcreate as the
  # wrong-mount catcher. It is NOT .bootstrap-done — that is
  # postcreate's, touched after the installs run. The scaffold seeds
  # .curated-home (an empty file); never .bootstrap-done.
  if [ ! -f "${curated_home}/.curated-home" ]; then
    : > "${curated_home}/.curated-home"
    echo "  seeded .curated-home marker"
  fi

  # The seed files, seed-if-absent from the repo-carried seed directory.
  local f seed
  for f in "${SEED_FILES[@]}"; do
    seed="${SEED_DIR}/${f}"
    if [ ! -e "${curated_home}/${f}" ]; then
      if [ ! -f "${seed}" ]; then
        echo "Error: seed file missing: ${seed}" >&2
        exit 1
      fi
      cp "${seed}" "${curated_home}/${f}"
      echo "  seeded ${f}"
    fi
  done
}

# ─── scaffold ─────────────────────────────────────────────────────────────────
cmd_scaffold() {
  local workspace_mount="" home_mount="" force="false"

  while [ "$#" -gt 0 ]; do
    case "$1" in
      --workspace-mount)
        workspace_mount="${2:-}"; shift 2 ;;
      --workspace-mount=*)
        workspace_mount="${1#*=}"; shift ;;
      --home-mount)
        home_mount="${2:-}"; shift 2 ;;
      --home-mount=*)
        home_mount="${1#*=}"; shift ;;
      --overwrite|--force)
        force="true"; shift ;;
      *)
        echo "Error: unknown scaffold argument '${1}'" >&2
        usage >&2
        exit 1 ;;
    esac
  done

  if [ -z "${workspace_mount}" ] || [ -z "${home_mount}" ]; then
    echo "Error: both mount sources are required." >&2
    echo "  Usage: scripts/devcontainer-manager.sh scaffold \\" >&2
    echo "    --workspace-mount /abs/path/to/repos-dir \\" >&2
    echo "    --home-mount /abs/path/to/curated-home" >&2
    exit 1
  fi

  echo "scaffold: workspace mount source → ${workspace_mount}"
  echo "scaffold: home mount source      → ${home_mount}"

  # (a) the curated home, then (b) the generated config — one act, two
  # jobs: the mount source must exist before the container starts, and
  # the config that names it is only correct once the home is real.
  provision_home "${home_mount}"
  write_config "${workspace_mount}" "${home_mount}" "${force}"

  echo "scaffold: done"
}

# ─── status ───────────────────────────────────────────────────────────────────
# Reads the generated config — the file the container actually opens — and
# gates the whole chain: config present, its mounts point at real
# directories, the curated home carries its marker and seeds. `verify` is
# folded in here; there is no middle file to check between them.
#   status [--config <path>] [--home-mount <src>]
cmd_status() {
  local config_file="${CONFIG_FILE}" home_override="" fail=0

  while [ "$#" -gt 0 ]; do
    case "$1" in
      --config)
        config_file="${2:-}"; shift 2 ;;
      --config=*)
        config_file="${1#*=}"; shift ;;
      --home-mount)
        home_override="${2:-}"; shift 2 ;;
      --home-mount=*)
        home_override="${1#*=}"; shift ;;
      *)
        echo "Error: unknown status argument '${1}'" >&2
        usage >&2
        exit 1 ;;
    esac
  done

  # (a) generated config present
  local workspace_mount="" home_mount=""
  if [ ! -f "${config_file}" ]; then
    echo "FAIL  generated config missing (${config_file})"
    echo "      run: scripts/devcontainer-manager.sh scaffold"
    echo "             --workspace-mount <src> --home-mount <src>"
    fail=1
  else
    echo "PASS  generated config present (${config_file})"
    workspace_mount="$(mount_source_of "${config_file}" "/workspaces/vscode")"
    home_mount="$(mount_source_of "${config_file}" "/home/dev")"
    if [ -n "${home_override}" ]; then
      home_mount="${home_override}"
    fi
  fi

  # (b) the mount sources exist — the host-side paths Docker substitutes.
  # Unresolvable (no config) → FAIL "cannot check", not a silent pass.
  check_mount_dir "${workspace_mount}" "/workspaces/vscode" \
    "workspace mount source" || fail=1
  check_mount_dir "${home_mount}" "/home/dev" "home mount source" || fail=1

  # (c) marker present — the wrong-mount catcher, the home's evidence.
  if [ -n "${home_mount}" ] && [ -f "${home_mount}/.curated-home" ]; then
    echo "PASS  .curated-home marker present (${home_mount})"
  elif [ -n "${home_mount}" ]; then
    echo "FAIL  .curated-home marker missing (${home_mount}/.curated-home)"
    fail=1
  else
    echo "FAIL  .curated-home marker missing: no home mount source (cannot check)"
    fail=1
  fi

  # (d) the structure + (e) the seeds, both under the curated home.
  check_entries "${home_mount}" HOME_DIRS -d "curated home structure" \
    directories || fail=1
  check_entries "${home_mount}" SEED_FILES -f "curated home seed files" \
    files || fail=1

  if [ "${fail}" -eq 0 ]; then
    echo "status: all checks passed"
  else
    echo "status: FAILURES present"
  fi
  return "${fail}"
}

# ─── config readers / status check helpers ────────────────────────────────────
# The mounts array is a list of flat strings ("source=...,target=...,
# type=bind"), so the source of a target is a line-level extraction: the
# mount string whose target= matches, with its source= value. Blank when
# there is no such mount (or no config).
mount_source_of() {
  local config_file="$1" target="$2" line
  [ -f "${config_file}" ] || { printf ''; return 0; }
  line="$(grep -F "target=${target}," "${config_file}" \
          | grep -F 'type=bind' | head -n 1 || true)"
  [ -n "${line}" ] || { printf ''; return 0; }
  # source= is the first key in every mount string; cut everything up to
  # and including it, then cut at the next comma (the target= key).
  line="${line#*source=}"
  printf '%s' "${line%%,*}"
}

#   $1 target, $2 host directory, $3 label — one mount-source gate
check_mount_dir() {
  local src="$1" target="$2" label="$3"
  if [ -z "${src}" ]; then
    echo "FAIL  ${label} not set in the config (target ${target})"
    return 1
  fi
  if [ ! -d "${src}" ]; then
    echo "FAIL  ${label} missing: ${src} (target ${target})"
    return 1
  fi
  echo "PASS  ${label} (${src} → ${target})"
  return 0
}

# Shared guard for the structure/seed checks: an unresolvable home (no
# mount source) cannot be inspected — FAIL "cannot check"; otherwise test
# each entry under the curated home and PASS/FAIL the whole list.
#   $1 curated home, $2 entries array name, $3 test flag (-d/-f),
#   $4 label, $5 plural noun for the PASS count
check_entries() {
  local curated_home="$1" entries_name="$2" test_flag="$3" label="$4" noun="$5"
  if [ -z "${curated_home}" ]; then
    echo "FAIL  ${label} missing: no home mount source (cannot check)"
    return 1
  fi
  local -n entries="${entries_name}"
  local e missing=()
  for e in "${entries[@]}"; do
    if [ "${test_flag}" "${curated_home}/${e}" ]; then continue; fi
    missing+=("${e}")
  done
  if [ "${#missing[@]}" -eq 0 ]; then
    echo "PASS  ${label} (${#entries[@]} ${noun})"
  else
    echo "FAIL  ${label} missing: ${missing[*]}"
    return 1
  fi
}

# ─── command dispatch ─────────────────────────────────────────────────────────
case "${1:-}" in
  scaffold) shift; cmd_scaffold "$@" ;;
  status)   shift; cmd_status "$@" ;;
  --help|-h|"") usage ;;
  *) echo "Error: unknown command '${1}'" >&2; usage >&2; exit 1 ;;
esac
