# Phase 4 — daily-driver toolchain.
# Base image matches the host shape (Debian 13 / trixie), digest-pinned so
# the build makes no floating network decision on the base either. Digest
# from Docker Hub (the amd64 tag manifest):
#   https://hub.docker.com/v2/repositories/library/debian/tags/trixie
# Re-pin: refresh that digest, rebuild, and re-check the trace below.
FROM debian:trixie@sha256:1c2fd3096624441883bc13fd646c376664b3ee8a990fde0f6246e567349512e9

# The container user matches the WSL host uid so files created in bind
# mounts are owned by the right user on the host side. Per-machine
# override: build.args in devcontainer.json.sample (the config is
# generated from it by the scaffold — see README).
ARG DEV_UID=1000
ARG DEV_GID=1000

# Locale: the locales package ships no generated locales; without this
# every shell warns "cannot change locale (en_US.UTF-8)".
ENV LANG=en_US.UTF-8
ENV LC_ALL=en_US.UTF-8

# Timezone: the container defaults to UTC while the host is local time.
# tzdata + the zoneinfo tree are already in the image; this sets the
# symlink + the TZ env so date/log timestamps match the host. Per-site
# override: build.args.TZ (the same pattern as DEV_UID/DEV_GID).
ARG TZ=America/New_York
ENV TZ=${TZ}
RUN ln -sf /usr/share/zoneinfo/${TZ} /etc/localtime && \
    echo "${TZ}" > /etc/timezone

# ── Base toolchain (Tier 1) ────────────────────────────────────────────────
# Package list grounded in a dev-box scan (same base) + observed
# session / bash-history usage. `apt-file` is the escape hatch for
# "which package provides X". `sudo` + the sudoers drop-in
# enable the runtime-install workflow: `sudo apt-get update && sudo apt-get
# install pkg` mid-session, no rebuild — the drift check in preflight.sh
# names what to commit back here. Why the drop-in is passwordless
# (devcontainer-scoped, single-user, no host exposure, load-bearing for two
# non-interactive uses): ADR-0026 (docs/adr/0026-passwordless-sudo-devcontainer-scoped.md).
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl wget git gh jq \
    openssh-client \
    python3 python3-venv python3-pip python3-dev \
    build-essential \
    ripgrep fd-find \
    vim less man-db manpages \
    procps lsof psmisc strace \
    tree htop file netcat-openbsd \
    tar gzip bzip2 xz-utils zstd zip unzip \
    patch diffutils dos2unix wl-clipboard \
    iproute2 iputils-ping \
    openssl \
    locales bash-completion apt-file \
    sudo \
    && sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen \
    && locale-gen \
    && groupadd -g ${DEV_GID} dev \
    && useradd -m -u ${DEV_UID} -g ${DEV_GID} -s /bin/bash dev \
    && echo 'dev ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/dev \
    && chmod 0440 /etc/sudoers.d/dev \
    && ln -sf /usr/bin/fdfind /usr/local/bin/fd \
    && rm -rf /var/lib/apt/lists/*

# GitHub Copilot CLI — NOT installed here. The `gh.io/copilot-install | bash`
# block that used to live above was the last pipe-to-bash fetch in the build:
# no sidecar, a floating "latest" version, and a device-code-login rationale
# (copilot-cli #1112) that the version pin now carries. Copilot joined the
# Manifest instead: `copilot/manifest.json` declares its version and sha256,
# and the postcreate copilot converge reconciles installed vs. pinned (no-op on a
# match, sha256-verified sudo install on a mismatch). Wanting a newer Copilot
# is a declared Manifest bump, not a rebuild.

# ── helm + kubectl (Kubernetes toolchain) ───────────────────────────────────
# Arch: linux/amd64 (host `uname -m` = x86_64). Both tools are hard pins and
# both downloads are sidecar-verified before installation:
# - kubectl: dl.k8s.io publishes a bare-hash `.sha256` sidecar per release;
#   the hash is combined with the install path and checked with
#   `sha256sum -c` before `chmod +x`.
# - helm: get.helm.sh publishes the tarball's `<tarball>.sha256sum` (hash +
#   filename, ready for `sha256sum -c`); checked before extraction. (helm
#   4's tarball name keeps the `v`: helm-vX.Y.Z-linux-ARCH.tar.gz.)
# The pins eliminate the floating version-resolution fetches this block used
# to make — dl.k8s.io stable.txt (kubectl) and helm's releases API (helm) —
# so the build makes no floating network decisions. Every fetch carries
# curl -f, and each `&&` link is load-bearing: an HTTP error or a checksum
# mismatch exits non-zero and fails the RUN. A wrong checksum fails the
# build — nothing installs over it.
# Re-pin procedure (after target versions are chosen):
#   1. kubectl: https://dl.k8s.io/release/stable.txt — or the named version.
#   2. helm:    https://github.com/helm/helm/releases/latest (tag, `v`-kept).
#   3. Bump KUBECTL_VERSION / HELM_VERSION below; the sidecars resolve from
#      the same version, so verification follows the pin automatically.
#   4. Rebuild and confirm the `bash -x` trace shows both verifications.
# Runs as root before USER dev; binaries land in /usr/local/bin.
ARG KUBECTL_VERSION=v1.37.4
ARG HELM_VERSION=v4.3.3
RUN ARCH=amd64 && \
    curl -fsL -o /usr/local/bin/kubectl \
      "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${ARCH}/kubectl" && \
    curl -fsL -o /tmp/kubectl.sha256 \
      "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${ARCH}/kubectl.sha256" && \
    echo "$(cat /tmp/kubectl.sha256)  /usr/local/bin/kubectl" \
      | sha256sum -c - && \
    rm /tmp/kubectl.sha256 && \
    chmod +x /usr/local/bin/kubectl && \
    curl -fsL -o /tmp/helm-${HELM_VERSION}-linux-${ARCH}.tar.gz \
      "https://get.helm.sh/helm-${HELM_VERSION}-linux-${ARCH}.tar.gz" && \
    curl -fsL -o /tmp/helm.tar.gz.sha256sum \
      "https://get.helm.sh/helm-${HELM_VERSION}-linux-${ARCH}.tar.gz.sha256sum" && \
    (cd /tmp && sha256sum -c helm.tar.gz.sha256sum) && \
    rm /tmp/helm.tar.gz.sha256sum && \
    tar -xzf /tmp/helm-${HELM_VERSION}-linux-${ARCH}.tar.gz \
      --strip-components=1 -C /usr/local/bin "linux-${ARCH}/helm" && \
    rm /tmp/helm-${HELM_VERSION}-linux-${ARCH}.tar.gz && \
    chmod +x /usr/local/bin/helm

# ── Package baseline (drift detection) ─────────────────────────────────────
# Build-time snapshot of the installed package list. Runtime
# `sudo apt-get install` packages show up as drift: preflight.sh container
# diffs live vs this baseline and names the uncommitted packages.
RUN dpkg-query -W > /var/lib/pkg-baseline

# Auth is NOT baked in: the curated home bind-mounts one host
# directory at the whole /home/dev — the mount rides the generated
# devcontainer.json (scaffold-written from devcontainer.json.sample), so
# sign-ins and shell state in ~/.copilot, ~/.ssh, and ~/.config/gh survive
# rebuilds.
USER dev
WORKDIR /workspaces/vscode
