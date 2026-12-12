# Copilot devcontainer

A reproducible devcontainer (VS Code + WSL2 + Docker) that provisions a
sandboxed environment running **Copilot in both forms** — the Copilot CLI
agent and the VS Code Copilot extension.

The load-bearing constraint: as much logic as possible lives in the
`Dockerfile` + `devcontainer.json`, so the build reproduces cleanly from
scratch on a second machine.

This README is the process doc. Rhythm: **do the step → run the check that
proves it → next step.** A second machine follows this top to bottom.

## Layout

- `.devcontainer/devcontainer.json.sample` — the committed config template:
  everything except the two per-machine mount sources, carried as
  placeholders
- `.devcontainer/devcontainer.json` — the **generated** config (gitignored;
  written by the scaffold from the sample). Opening this folder in VS Code
  triggers the build
- `Dockerfile`
- `preflight.sh` — self-verifying checks (`host` / `container` modes)
- `postcreate.sh` — the postCreateCommand chain, formalized: the every-start
  block (git safe-directory, seed-and-verify, preflight, and the copilot
  converge) and the marker-gated block (the skills deploy)
- `samples/activate.env.sample` — the baseline-shape values sample for the
  Shell Activation Seam (convention: [docs/shell-activation.md](../docs/shell-activation.md))
- `samples/curated-home/` — the seed files the scaffold drops into the
  curated-home root (`.bashrc`, `.profile`, `.activate_env_defaults`)
- `README.md` — this file

Host-side: `scripts/devcontainer-manager.sh` (repo root) — the scaffold +
status manager: the scaffold provisions the curated home **and writes the
generated config** from the sample; the `status` gate is what proves the
provisioning.

## Host layer

The host is a WSL2 distro with Docker. These steps run on the host, not in
the container.

### 1. Install Docker

```bash
sudo apt-get update
sudo apt-get install -y docker.io
sudo systemctl enable --now docker
```

On Debian 13 (trixie) this installs `docker.io 26.1.5` and creates the
`docker.service` + `docker.socket` symlinks. The daemon starts under systemd.

**Your WSL user needs the docker group** (or every `docker` call needs
`sudo`). Use the distro's default user — the one VS Code connects as. On a
fresh box:

```bash
sudo usermod -aG docker <your-wsl-user>
```

Group changes take effect on the **next login session** — open a new shell
before the check below.

**Check:** the daemon responds.

```bash
docker run --rm hello-world
```

Expected output:

```
Hello from Docker!
This message shows that your installation appears to be working correctly.
```

### 2. Verify the host layer

```bash
bash devcontainer/preflight.sh host
```

All four checks PASS once steps 1 and 3 are done. The check is robust to the
shell context: `code` is only on PATH inside the VS Code WSL terminal (it
wraps the server's `remote-cli/code`, which needs the live WSL runtime), so
the preflight falls back to the integration-presence signal (`.vscode-server`
in `$HOME`) and checks the Windows VS Code extensions dir for Remote -
Containers. That means it passes from any shell — including a plain SSH
session — and reproduces on a second machine.

Expected output:

```
PASS  WSL2 kernel (6.18.54.1-microsoft-standard-WSL2)
PASS  docker installed + daemon responding
PASS  VS Code WSL integration (.vscode-server present)
PASS  Remote - Containers extension (installed)
```

### 3. Install VS Code + Remote - Containers

VS Code runs on the **Windows host** and connects into WSL (and, via Remote
- Containers, into the container). Same shape on the work laptop.

**3a. Install VS Code on Windows** — the one step that isn't a shell command.
Download from https://code.visualstudio.com and run the installer.

**3b. Connect to WSL** — in VS Code, open the Command Palette
(`Ctrl+Shift+P`) and connect to the WSL distro (Remote Explorer → the WSL
target → *Connect to WSL*). This installs the VS Code Server into the distro
(`~/.vscode-server`) and makes the `code` CLI available in the WSL terminal.

**3c. Install the Remote - Containers extension** — in VS Code, install
`ms-vscode-remote.remote-containers` (the "Dev Containers" extension). It
lives in the Windows VS Code and orchestrates the container build.

**Check:** the integration is active and the extension is installed.

```bash
ls ~/.vscode-server >/dev/null 2>&1 && echo "WSL integration: OK"
ls "/mnt/c/Users/$USER/.vscode/extensions" 2>/dev/null | grep remote-containers
```

Expected output:

```
WSL integration: OK
ms-vscode-remote.remote-containers-0.469.0
```

**3d. Tell Dev Containers where docker lives** — in VS Code user settings
(`Ctrl+,` → JSON):

```json
"dev.containers.executeInWSL": true,
"dev.containers.executeInWSLDistro": "Debian"
```

Why: the repos dir is a **Windows drive** (mounted into WSL under
`/mnt/<drive>`), and the Dev Containers extension's default is
to "only execute in WSL for workspace folders in WSL" — a folder under
`/mnt/<drive>` counts as Windows, so it looks for docker on the Windows
PATH and fails with `Executable 'docker' not found`. These settings force
the CLI into the WSL distro, where `docker.io` lives. They are
**application-scoped** (user settings only — workspace settings are
ignored), so this is a one-time per-machine step. Settings Sync carries
it to a second machine automatically if you use it.

## Container layer

The container layer is the `Dockerfile` + `devcontainer.json`. The
`Dockerfile` creates a `dev` user whose uid
matches the WSL host user (build args `DEV_UID`/`DEV_GID`, default 1000 —
the first-user uid on a fresh distro). The Copilot CLI is **not** in the
image: the `gh.io/copilot-install | bash` build-time fetch is gone, and
`copilot/manifest.json` declares its version and sha256 instead — the
postcreate **copilot converge** reconciles installed vs. pinned (no-op on a
match, sha256-verified `sudo install` to `/usr/local/bin` on a mismatch).
Wanting a newer Copilot is a declared Manifest bump, not a rebuild. The **generated** `devcontainer.json`
(see the persistence section) adds the
`github.copilot` VS Code extension, bind-mounts the centralized repos dir
and the curated home over the whole `/home/dev` (so sign-in survives
rebuilds), opens the
repo root, and wires `postcreate.sh` as `postCreateCommand` (`bash
devcontainer/postcreate.sh`), which runs the container preflight inside its
every-start block, so a fresh build proves itself.

### 4. Reopen the folder in the container

Open the `devcontainer/` folder in a VS Code window connected to the WSL
distro (the green `WSL: <distro>` badge, bottom-left). VS Code detects
`.devcontainer/devcontainer.json` and offers the build.

**Known quirk (VS Code 1.145):** the
`Dev Containers: Reopen in Container` command is *hidden from the command
palette* in 1.145 — the core workbench suppresses the extension's
connect-family commands (all of them carry a `hideConnectCommands` guard)
and surfaces the flow as a notification instead. The command itself is
alive: the core's own Remote Explorer "Dev Container" entry invokes the
same `remote-containers.reopenInContainer`.

So the reliable paths are, in order:

1. **The reopen notification** — bottom-right, when the folder with
   `.devcontainer/` is open. If you previously dismissed it with
   "don't show again", first run
   `Dev Containers: Reset Don't Show Reopen Notification`, then reopen
   the folder.
2. **Remote Explorer** — the `WSL: <distro>` target → the **Dev
   Container** entry.

**Check:** the window title and status bar show the container, and the
terminal shows `postCreateCommand` running the container preflight.

Two things to expect:

- The window opens at the **repo root**
  (`copilot-agentic-engineering`), not the `devcontainer/` subfolder —
  that's `workspaceFolder` doing its job.
- VS Code warns that **performance may be degraded** — the standard notice
  for a workspace on a Windows drive (9p). Expected, harmless for this use.

Expected output (first build):

```
Running the postCreateCommand from devcontainer.json...

[16509 ms] Start: Run in container: /bin/sh -c bash devcontainer/postcreate.sh
postcreate: curated home verified (/home/dev)
FAIL  Copilot CLI
INFO  Copilot auth: not signed in — run 'copilot login' (device code flow)
…
postcreate: warning: preflight reported failures (see above)
── copilot converge ──
  copilot CLI installed: none
→ Installing pinned copilot v1.0.124 (not installed)
  ✓ copilot CLI installed: none → v1.0.124 (/usr/local/bin/copilot)
postcreate: copilot converge done
postcreate: skills deployed — marker touched (/home/dev/.bootstrap-done)
```

(First start: the preflight runs *before* the copilot converge, so it
reports copilot not-yet-installed — a report, not a gate — and the
converge then installs the Manifest pin. Later starts report the pinned
version and the converge no-ops.)

### 5. Sign in to the Copilot CLI (one-time, per machine)

In a container terminal:

```bash
copilot login
```

The container is a known headless environment, so the CLI defaults to the
**device code flow**: it prints a one-time code and polls. Enter the code
at `https://github.com/login/device` in your browser (the Windows host),
authorize, and the terminal completes.

Expected output:

```
To authenticate, visit https://github.com/login/device and enter code 89A6-CE23
Waiting for authorization...
Failed to open browser. Please visit https://github.com/login/device and enter the code 89A6-CE23 manually.
```

(after authorizing in the browser: `Signed in successfully`)

**Where the token lives** — see the Persistence section below (the
curated home makes login one-time per machine).

**Check:** the preflight reports the stored token, before and after a
container restart — and after a full rebuild (see below).

Expected output (after `docker restart`):

```
PASS  Copilot CLI (GitHub Copilot CLI 1.0.124.)
INFO  Copilot auth: token stored (~/.copilot/config.json)
```

### Persistence: the manager instantiates the config

The container is a sandbox over your real repos, not a copy of them. Two
mounts, two purposes — and the whole per-machine delta is the two mount
sources:

- **Repos dir bind-mounted** — the centralized projects dir on the host
  (the scaffold's `--workspace-mount` source) is mounted at
  `/workspaces/vscode`. Edits in the container land in the WSL-side
  checkout directly; there is no sync step. All your projects are
  reachable from the sandbox.
- **Curated home bind-mounted** — one host directory of `$HOME` artifacts,
  curated by hand, mounted at the container's **whole `/home/dev`** (the
  scaffold's `--home-mount` source). It replaces the three per-subdir
  mounts: `~/.copilot` (the token and CLI state), `~/.ssh` (keys +
  known_hosts), and `~/.config/gh` (`gh` auth) all persist across
  rebuilds, and everything else in `$HOME` (gitconfig, venvs, caches, the
  managers' skills) persists too.

**The config is generated, not resolved.** `devcontainer.json` is not
committed — it is output. `.devcontainer/devcontainer.json.sample` is the
committed template: everything except the two mount sources, carried as
placeholders. The scaffold takes the two per-machine values as flags and
writes the gitignored `devcontainer/.devcontainer/devcontainer.json` from
it — the per-machine values live in the generated file, and nothing else:
no env var, no `.env`, no per-machine override template.

```bash
bash scripts/devcontainer-manager.sh scaffold \
  --workspace-mount /path/to/repos \
  --home-mount /path/to/curated-home
```

Both sources are **host-side paths, always** — they are the values Docker
substitutes. Mount sources must exist before the first build (below).

**Where the token lives.** The container has no system keychain
(libsecret), so the CLI stores the OAuth token in a plaintext file at
`~/.copilot/config.json` (mode 600). `~/.copilot` resolves inside the
curated home, so the token lives on the WSL filesystem under your
`--home-mount` directory — **login is one-time per machine**, and even a
full tear-down/rebuild comes back signed in. Same pattern for `gh` auth
and ssh keys — three former per-subdir mounts' worth of
persistence in one mount.

**Provisioning: the scaffold provisions the home and writes the config.**
Docker refuses to start the container if a bind source path is missing
(`bind source path does not exist`), and a missing source hard-fails
container start *before* postCreateCommand runs — the rule is
provisioning, not convention: the source is a host-side act. The scaffold
does both jobs in one act, replacing the old per-directory `mkdir -p`
line. It creates the curated-home root and its structure (`.ssh/`,
`.config/gh/`, `.copilot/`, `.pi/agent/`, `.agents/`, `dev/`,
`.cache/pip/`), seeds the `.curated-home` marker and the seed files
(`.bashrc`, `.profile`, `.activate_env_defaults` from
`samples/curated-home/`), and writes the generated `devcontainer.json`
from the sample with both mount sources filled in. Run it as
your user — a root-created dir becomes a root-owned mount and the
container's writes land root-owned on the host.

**Re-run behavior: the sample is the source of truth.** Re-running the
scaffold diffs the generated file against what the sample would produce
and warns on drift; `--force` (`--overwrite`) clobbers. The generated
file is output, not edited.

`devcontainer-manager.sh status` is the diagnostic gate that proves the
provisioning: the generated config present, both mount sources exist,
the marker, the structure, the seeds — PASS/FAIL lines, exit 1 on any
FAIL (`--config <path>` reads a config other than the default).

**The migration (the content drop) — once, before the first rebuild.**
The scaffold seeds the *structure*; the *content* is a one-time manual
action. Before the first rebuild after the curated-home mount lands,
copy the live state into the curated home — without it, Copilot,
ssh, and gh all start fresh on the first rebuild:

```bash
cp -a ~/.copilot    /path/to/curated-home/
cp -a ~/.ssh        /path/to/curated-home/
cp -a ~/.config/gh  /path/to/curated-home/.config/
```

Note: `cp -a` preserves the source's permissions, so the developer's
`~/.ssh` should itself be 700 — the scaffold's `chmod 700 .ssh` covers
only the fresh-home case.

- **Matching-uid user** — the Dockerfile creates `dev` with the host uid
  (`DEV_UID`/`DEV_GID` build args, default 1000), so files the container
  writes into the bind mounts are host-owned, and git doesn't refuse the
  repos with "dubious ownership". `postCreateCommand` adds a
  `safe.directory '*'` guard as insurance for the case where the uids
  don't match (the container is a sandbox; the repos are yours).

### 6. (Fallback) Authenticate with a token env var

If the device code flow misbehaves — the known WSL2 flake is
[github/copilot-cli#1112](https://github.com/github/copilot-cli/issues/1112):
device-code polling hangs because WSL2's monotonic clock ticks faster than
real time, driving a `slow_down` loop (fixed in later CLI releases — the
Manifest pin is how a newer Copilot arrives now: bump `copilot.version` in
`copilot/manifest.json`) — use a token env var
instead. The CLI checks, in order: `COPILOT_GITHUB_TOKEN`, `GH_TOKEN`,
`GITHUB_TOKEN`.

The token must be a **fine-grained PAT** (prefix `github_pat_`) owned by
your *personal* account with the **Copilot Requests** account permission.
Classic `ghp_` PATs are not supported.

```bash
export COPILOT_GITHUB_TOKEN=github_pat_...
```

An env var silently overrides a stored `copilot login` token — unset it to
go back to the stored login.

### Seed-and-verify

The curated home is the source of truth for `$HOME` artifacts; the
postcreate script deploys, verifies, and refreshes each artifact per its own
rule — a one-size seed would be wrong for a file that is meant to be
regenerated. Per-artifact rules:

| Artifact | Rule |
|----------|------|
| `~/.gitconfig` | no seed at all — under the whole-home mount the curated-root `.gitconfig` *is* `$HOME/.gitconfig`, so a seed would be a self-copy |
| `~/.kube/config` | refresh-if-regenerated (the curated copy is the source of truth) |
| future artifacts | each carries its own rule — the pattern is per-artifact, not one-size |

Two markers, two cadences:

- **`.curated-home`** — seeded by the host-side scaffold (pre-container),
  verified **every start** by the postcreate script: the wrong-mount
  catcher. A fresh or wrong-mounted home is loud, not silently wrong.
- **`.bootstrap-done`** — in the curated home (so it persists across
  rebuilds), touched **after** the skills deploy runs. It gates the
  skills install and evidences that the skills were deployed. The
  copilot converge is *not* gated — copilot is not in the image at all,
  so a rebuild deletes it. The converge runs **every start** and
  self-heals — version-gated against its Manifest pin, so a start where
  the pinned version already matches makes no network call.
  **Re-converge (skills):** delete the
  marker, rebuild — the one deliberate act for picking up a newer
  package.

### Bootstrap sequence

The once-per-machine provisioning order, as manual steps (the automation —
a provisioning manager or a `wizard`-skill provisioning step — is a later
ticket):

1. **Scaffold the curated home** (host-side, pre-container): create every
   mount source, seed the `.curated-home` marker, write the generated
   `devcontainer.json`.
2. **Run the manager installs** (in-container): the copilot converge
   and the skills deploy. The copilot converge runs **every start**
   (ungated — copilot is not in the image); the skills deploy
   runs **once**, gated behind the `.bootstrap-done` marker.
3. **Set the model values** — in the repo's `.local/activate.env` (the
   values file) or, site-wide, `~/.activate_env_defaults` with the
   set-if-unset idiom. See
   [docs/shell-activation.md](../docs/shell-activation.md).

### Daily-driver toolchain

The Dockerfile carries the full Tier 1 toolchain, not a bare minimum: the
package list is grounded in observed day-to-day usage on the same Debian 13
base. Core (git, gh,
jq, curl, wget), remote work (openssh-client), python3 + venv + pip + dev,
build-essential (native python builds), ripgrep + fd, vim/less/man-db/manpages,
process debugging (procps, lsof, psmisc incl. pstree, strace), inspection
(tree, htop, file, netcat-openbsd), archives (incl. zip + unzip),
diff/patch, network (iproute2, iputils-ping), openssl, and QoL (locales,
bash-completion, apt-file). The system/GUI layer is deliberately excluded —
the container stays headless. `tmux` is out by design (session persistence
fights the ephemeral-sandbox identity; separate ops-environment work).

**Runtime installs (sudo + drift check).** A discovered package should cost
a 10-second install, not a rebuild:

1. `sudo apt-get update && sudo apt-get install pkg` — the `dev` user has
   passwordless sudo (sudoers drop-in in the Dockerfile).
2. Keep working.
3. The preflight drift check (or `comm -13` against
   `/var/lib/pkg-baseline`) names the uncommitted package.
4. Commit it to the Dockerfile; the next rebuild is clean and the drift
   line reads `package baseline: clean`.

**The copilot converge (manifest-gated).** The Copilot CLI ships with the
repo, not the image. `copilot/manifest.json` declares
`version` and `sha256`; the postcreate script's
`scripts/copilot-converge.sh` step compares
`copilot --version` against the pin and no-ops when they match (no network
call), and on a mismatch downloads the release tarball
(`copilot-linux-x64.tar.gz`), verifies its sha256 against the declared pin,
and `sudo install -m 0755`s the binary to `/usr/local/bin` — sudo because
that directory is root-owned in the image. The old "latest is
intentional" workaround is gone with the build-time fetch: a newer Copilot
is a Manifest bump.

**K8s toolchain + skills.** The Dockerfile carries no node — the public
container needs none: the copilot converge is curl + sha256sum + sudo,
and the managers are bash. The k8s toolchain — helm + kubectl — is part
of the baseline at **pinned versions** (`ARG KUBECTL_VERSION` /
`ARG HELM_VERSION`), each fetch verified against the tool's own sha256
sidecar — the pins eliminate the floating stable-endpoint fetches, so
the build makes no floating network decisions. The skills deploy,
`scripts/skill-manager.sh install-all`, lands them in `~/.agents/skills`
— they are home-side, so they persist across rebuilds and re-install
cheaply on every build.

**Naming.** The container is `copilot-devcontainer` / container name
`cae-dev` — the names live in the committed sample
(`devcontainer.json.sample`), and the generated config carries them
through on every scaffold.

**Local-LLM path.** `COPILOT_PROVIDER_*` → the model server endpoint,
working from inside the container: the values ride the Shell Activation
Seam (the `MODEL_SERVER_URL` / `MODEL_API_KEY` pair — see
[docs/shell-activation.md](../docs/shell-activation.md)). The preflight
checks reachability to the model server (endpoint from
`MODEL_SERVER_URL`; unset = silent skip) — a check, not an assumption.

## Per-install personal values

The repo carries **neutral committed samples** for the personal
infrastructure values; the real values live in gitignored per-install
config. The doctrine the credentials rule establishes applies throughout:
*a committed file may name where the value lives, never the value.*

| Value | Committed sample | Per-install source |
|-------|------------------|--------------------|
| Model server endpoint + API key | `devcontainer/samples/activate.env.sample` (placeholders) | `.local/activate.env` (gitignored) — `MODEL_SERVER_URL` / `MODEL_API_KEY`, or site-wide in `~/.activate_env_defaults` with the set-if-unset idiom |
| Copilot provider values | `devcontainer/samples/activate.env.sample` | `.local/activate.env` (gitignored) |

**How a new install supplies them.** Copy the sample to
`.local/activate.env`, fill in the model endpoint and key (and the
`COPILOT_PROVIDER_*` family if you use the local-LLM path), and wire the
entry point per [docs/shell-activation.md](../docs/shell-activation.md).

**Graceful degradation.** A fresh install with no values set keeps the
samples' placeholders. The preflight's model-server reachability check
reads `MODEL_SERVER_URL` — unset means a silent skip (the activation
seam's unset-note is the discoverability home), not an abort. No
consumer crashes on the placeholder.

## The VS Code Copilot extension

`devcontainer.json` installs `github.copilot` into the container's VS Code
server on create. Its sign-in is separate from the CLI's: it uses VS Code's
own GitHub account flow (the account you're signed in with in the editor).
Both forms of Copilot are then available: the CLI in the terminal, the
extension in the editor.

## Reproduce on a second machine

The work laptop is the same shape: Windows + WSL2 + `docker.io` + VS Code.
From a `git clone` of this repo, top to bottom:

1. **Host layer** — steps 1–3d above: `docker.io` + docker group, VS Code
   + WSL integration + Dev Containers extension, and the two
   `dev.containers.executeInWSL*` user settings (Settings Sync carries
   them if you use it). Verify with `bash devcontainer/preflight.sh host`.
2. **Scaffold the curated home** — `bash
   scripts/devcontainer-manager.sh scaffold --workspace-mount
   /path/to/repos --home-mount /path/to/curated-home` (host-side,
   pre-container): the scaffold provisions the home *and writes the
   generated config*; the mount
   sources must exist before the first build, or Docker refuses container
   start. `devcontainer-manager.sh status` exiting 0 is the gate.
3. **Migrate the content** (once, before the first rebuild) — copy
   `~/.copilot`, `~/.ssh`, and `~/.config/gh` into the
   curated home; the persistence section ("The migration (the content
   drop)") carries the commands. The scaffold seeds the structure; the
   content drop is what keeps Copilot, ssh, and gh signed in.
4. **Reopen** — open the `devcontainer/` folder in a WSL window → the
   reopen notification (or Remote Explorer → Dev Container). The build
   runs; `postCreateCommand` prints the green preflight.
5. **Wire the entry point** — in a container terminal, wire
   `source <repo>/.local/activate.env` from the shell rc / terminal
   profile (the manual shim-install steps in
   [docs/shell-activation.md](../docs/shell-activation.md), "Installing
   the shim", step 4). Load-bearing for Copilot's model: the values file
   is what loads the `COPILOT_PROVIDER_*` family (the README's
   "Local-LLM path" section above).
6. **Sign in once** — `copilot login` in a container terminal, device code
   in your browser. The token lands inside the curated home and
   survives every future rebuild on that machine.
7. **If the machine differs** (repos dir location, curated home path,
   uid) — the mount sources ride the scaffold's two flags; anything else
   per-machine (e.g. a non-1000 uid) is a `build.args` change in the
   committed sample. The generated `devcontainer.json` is never hand-
   edited: re-run the scaffold with `--force` and it rewrites the
   generated file from the sample.

That's the whole setup. Everything else is in the files.
