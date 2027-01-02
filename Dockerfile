ARG DOCKER_IMAGE_TAG_UV=debian-slim
# The base image is switched per bake target / compose service so that one Dockerfile
# produces every image variant:
# - futureys/claude-code-python-development: ghcr.io/astral-sh/uv:<tag> (Debian)
# - futureys/claude-code-playwright-python:  mcr.microsoft.com/playwright/python:<tag> (Ubuntu)
#   Building the Playwright base (browsers and their OS dependencies) is delegated to the
#   official image instead of being maintained here.
ARG BASE_IMAGE=ghcr.io/astral-sh/uv:debian-slim
FROM ghcr.io/astral-sh/uv:${DOCKER_IMAGE_TAG_UV} AS uv
FROM ${BASE_IMAGE} AS base
# - Using uv in Docker | uv
#   https://docs.astral.sh/uv/guides/integration/docker/#installing-uv
# No-op when the base image is the uv image itself; required for other base images.
COPY --from=uv /usr/local/bin/uv /usr/local/bin/uvx /usr/local/bin/
ARG VERSION_MANAGED_SETTINGS_JSON
ARG VERSION_CLAUDE_CODE
# Reason: This is not secret but tool name includes the word:`secrets`
# hadolint ignore=DL3064
ARG VERSION_GIT_SECRETS
ARG VERSION_HOL_GUARD
ARG VERSION_BETTERLEAKS
ARG GCLOUD_VERSION
ARG GWS_VERSION
# TARGETARCH (not BUILDARCH): the gws binary must match the image platform, which differs
# from the build machine when cross-building linux/arm64 on an amd64 runner via QEMU.
ARG TARGETARCH
WORKDIR /workspace
# - Using uv in Docker | uv
#   https://docs.astral.sh/uv/guides/integration/docker/#caching
ENV UV_LINK_MODE=copy
# Reason: The distribution release (Debian stable / Ubuntu, fixed by the base image) only
#         receives security and critical fixes, and pinning a suite such as `/stable` would
#         exclude the fixes from the security suite (e.g. `trixie-security`).
# hadolint ignore=DL3008
RUN apt-get update && apt-get install --no-install-recommends -y \
    #   For running Semgrep, otherwise following error occurs:
    #   Fatal error: exception Failure: ca-certs: no trust anchor file found, looked into
    #     /etc/ssl/certs/ca-certificates.crt,
    #     /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem,
    #     /etc/ssl/ca-bundle.pem.
    ca-certificates \
    # To install Claude Code
    curl \
    # To enable Claude Code sandbox
    # - Configure the sandboxed Bash tool - Claude Code Docs
    #   https://code.claude.com/docs/en/sandboxing#set-up-linux-and-wsl2
    bubblewrap \
    socat \
    # To interact with GitHub repositories
    git \
    # To install git-secrets
    make \
    #   For `ps` command, otherwise following error occurs when running claude-code::
    # - [BUG] Node.js error when `ps` is unavailable · Issue #2276 · anthropics/claude-code
    #   https://github.com/anthropics/claude-code/issues/2276
    procps \
    # To install GitHub CLI, git-secrets and Betterleaks
    wget \
    # Already in the base image; listed only to upgrade it (with any dependencies it needs) to
    # the security fix for CVE-2026-124851 (1.5.7+dfsg-1+deb13u1 on Debian trixie) ahead of a
    # base image rebuild, without running a full `apt-get upgrade`. Remove once the base image
    # ships the fixed version.
    libzstd1 \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*
# Force the Claude Code sandbox on for every session in this container:
# managed settings take precedence over user/project settings and cannot be
# overridden from inside a session.
# - Enterprise sandbox settings and managed policy settings - Claude Code Docs
#   https://code.claude.com/docs/en/sandboxing#enterprise-sandbox-settings
#   https://code.claude.com/docs/en/settings#managed-settings
# Source: https://github.com/yukihiko-shinoda/claude-code-settings-file/blob/main/managed-settings.json
# Pinned to a commit SHA so the policy cannot change without a reviewed PR; Renovate proposes
# bumps to the head of main (see renovate.json).
# ADD creates /etc/claude-code automatically; remote files default to mode 0600, so set 0644 explicitly.
ADD --chmod=0644 https://raw.githubusercontent.com/yukihiko-shinoda/claude-code-settings-file/${VERSION_MANAGED_SETTINGS_JSON}/managed-settings.json /etc/claude-code/managed-settings.json
# git credential source for GitHub HTTPS operations: reads the
# GIT_AUTH_TOKEN Docker secret, mounted at /run/secrets/GIT_AUTH_TOKEN,
# instead of relying solely on VS Code Dev Containers' own git config
# forwarding from the host -- see git-agent-credential-helper.sh for why
# this coexists with, rather than replaces, that forwarding.
# The helper is registered per host by entrypoint.sh at container start (GH_HOST,
# default github.com), not here, so the published image isn't tied to one GitHub host.
# NOTE: GIT_AUTH_TOKEN is only usable outside Claude Code's sandbox:
# https://github.com/anthropics/claude-code/issues/95752
# For authenticated git commands run by Claude Code itself, mount the token
# directory of github-app-token-refresher (see README.md).
COPY ./distributions/git-agent-credential-helper.sh /usr/local/bin/git-agent-credential-helper
RUN chmod +x /usr/local/bin/git-agent-credential-helper
# Issues short-lived GitHub App tokens for the helper above and the gh wrapper below. Runs in a container
# of its own, which alone gets the private key.
COPY --chmod=0755 ./distributions/github-app-token-refresher.sh /usr/local/bin/github-app-token-refresher
COPY --chmod=0755 ./distributions/gh-agent.sh /usr/local/bin/gh
# Claude Code
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# - Troubleshoot installation and login - Claude Code Docs
#   https://code.claude.com/docs/en/troubleshoot-install#verify-your-path
# This setting should be set before running the installation script, otherwise installation may fail with the following error:
#   56.76 ⚠ Setup notes:
#   56.76   ● Native installation exists but ~/.local/bin is not in your PATH. Run:
#   56.76 
#   56.76     echo 'export PATH="$HOME/.local/bin:$PATH"' >> your shell config file && source your shell config file
#   58.77 
#   58.77 ✔ Claude Code successfully installed!
#   58.77 
#   58.77   Version: 2.1.197
#   58.77 
#   58.77   Location: ~/.local/bin/claude
#   58.77 
#   58.77 
#   58.77   Next: Run claude --help to get started
#   58.77 
#   58.77 ⚠ Setup notes:
#   58.77   ● Native installation exists but ~/.local/bin is not in your PATH. Run:
#   58.77 
#   58.77     echo 'export PATH="$HOME/.local/bin:$PATH"' >> your shell config file && source your shell config file
#   60.79 
#   60.82 
#   60.82 ✅ Installation complete!
ENV PATH="/root/.local/bin:${PATH}"
RUN curl -fsSL https://claude.ai/install.sh | bash -s "${VERSION_CLAUDE_CODE}"
ENV DISABLE_AUTOUPDATER=1
# GitHub CLI
# - cli/docs/install\_linux.md at trunk · cli/cli
#   https://github.com/cli/cli/blob/trunk/docs/install_linux.md#debian
RUN mkdir -p /etc/apt/keyrings \
 && chmod -R 0755 /etc/apt/keyrings \
 && out=$(mktemp) && wget -nv -O"$out" https://cli.github.com/packages/githubcli-archive-keyring.gpg \
 && tee /etc/apt/keyrings/githubcli-archive-keyring.gpg > /dev/null < "$out" \
 && chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
 && mkdir -p /etc/apt/sources.list.d \
 && chmod -R 0755 /etc/apt/sources.list.d \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | tee /etc/apt/sources.list.d/github-cli.list > /dev/null \
 && apt-get update && apt-get install --no-install-recommends -y \
    gh/stable \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*
# git-secrets
# - awslabs/git-secrets: Prevents you from committing passwords and other sensitive information to a git repository.
#   https://github.com/awslabs/git-secrets
# GitHub publishes no checksum/signature for tag source tarballs; provenance relies on HTTPS plus the pinned tag.
RUN version="${VERSION_GIT_SECRETS}" \
 && workdir=$(mktemp -d) \
 && wget -nv -O"$workdir/git-secrets.tar.gz" "https://github.com/awslabs/git-secrets/archive/refs/tags/${version}.tar.gz" \
 && tar -xzf "$workdir/git-secrets.tar.gz" -C "$workdir" \
      "git-secrets-${version}/Makefile" "git-secrets-${version}/git-secrets" "git-secrets-${version}/git-secrets.1" \
 && make -C "$workdir/git-secrets-${version}" install \
 && rm -rf "$workdir"
# Betterleaks (successor to Gitleaks by its original author; Gitleaks itself is
# security-patch-only and its last release is built with an outdated Go toolchain)
# - betterleaks/betterleaks: Find leaked secrets everywhere
#   https://github.com/betterleaks/betterleaks
# v2 has no staged-changes mode of its own; see distributions/git-hooks/pre-commit for how the
# staged changes are passed to it.
RUN version="${VERSION_BETTERLEAKS}" \
 && case "$(dpkg --print-architecture)" in \
      amd64) arch=x64 ;; \
      arm64) arch=arm64 ;; \
      *) echo "Unsupported architecture for betterleaks: $(dpkg --print-architecture)" >&2; exit 1 ;; \
    esac \
 && tarball="betterleaks_${version}_linux_${arch}.tar.gz" \
 && workdir=$(mktemp -d) \
 && wget -nv -O"$workdir/$tarball" "https://github.com/betterleaks/betterleaks/releases/download/v${version}/${tarball}" \
 && wget -nv -O"$workdir/checksums.txt" "https://github.com/betterleaks/betterleaks/releases/download/v${version}/checksums.txt" \
 && expected=$(awk -v f="$tarball" '$2 == f {print $1}' "$workdir/checksums.txt") \
 && actual=$(sha256sum "$workdir/$tarball" | awk '{print $1}') \
 && if [ -z "$expected" ] || [ "$expected" != "$actual" ]; then \
      echo "betterleaks checksum verification failed: expected '$expected', actual '$actual'" >&2; exit 1; \
    fi \
 && tar --no-same-owner -xzf "$workdir/$tarball" -C "$workdir" betterleaks \
 && install -m 0755 "$workdir/betterleaks" /usr/local/bin/betterleaks \
 && rm -rf "$workdir"
COPY --chmod=0755 distributions/git-hooks/ /usr/local/share/git-hooks/
# Global git secret-scanning hooks (git-secrets + betterleaks).
# core.hooksPath and the git-secrets AWS pattern registration go to the --system scope
# (/etc/gitconfig, plus an included side file for the AWS patterns, since git-secrets'
# --register-aws only supports writing --global) rather than --global (/root/.gitconfig):
# VS Code Dev Containers only copies the host's ~/.gitconfig into the container when the
# container doesn't already have one, so writing to /root/.gitconfig here would pre-empt that
# copy and silently drop the host's user.name/user.email. git-secrets reads patterns via merged
# config (no scope flag), so system-scoped patterns are still picked up during scans. This is
# static, deterministic config with no runtime dependency, so it's baked into the image here
# rather than reapplied by entrypoint.sh on every container start -- /etc/gitconfig isn't a
# volume and isn't touched by anything between starts, so a build-time write is sufficient.
# core.hooksPath makes Git ignore each repo's own .git/hooks/, so every global hook chains to
# a same-named repo-local hook via _local-hook-exec.
RUN git config --system core.hooksPath /usr/local/share/git-hooks \
 && git config --system include.path /etc/git-secrets-aws.gitconfig \
 && GIT_CONFIG_GLOBAL=/etc/git-secrets-aws.gitconfig git secrets --register-aws --global
COPY --chmod=0755 distributions/entrypoint.sh /usr/local/bin/entrypoint
ENTRYPOINT [ "entrypoint" ]
CMD ["claude"]
# Google Cloud CLI (gcloud)
# - Install gcloud CLI | Google Cloud SDK Documentation
#   https://docs.cloud.google.com/sdk/docs/install#deb
# Reason: Same as the first `apt-get install` above.
# hadolint ignore=DL3008
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
        apt-transport-https \
        ca-certificates \
        gnupg \
 && apt-get -y autoremove \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*
# Known blind spot of the Trivy scan: google-cloud-cli vendors urllib3 copies without package
# metadata, which Trivy cannot version and so never reports. As of 594.0.1, gsutil
# (platform/gsutil/third_party/urllib3, 2.2.2) and bq (platform/bq/third_party/urllib3, 1.26.9) are
# affected by CVE-2026-97687 and CVE-2026-97689 (fixed in urllib3 2.8.0), while gcloud itself
# (lib/third_party/urllib3) already has 2.8.0. Re-check these on each GCLOUD_VERSION bump, e.g.
#   grep -h '^__version__' /usr/lib/google-cloud-sdk/platform/*/third_party/urllib3/{,src/urllib3/}_version.py
RUN curl https://packages.cloud.google.com/apt/doc/apt-key.gpg | gpg --dearmor -o /usr/share/keyrings/cloud.google.gpg \
 && echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" > /etc/apt/sources.list.d/google-cloud-sdk.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends google-cloud-cli=${GCLOUD_VERSION}-0 \
 && apt-get -y autoremove \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*
# gws (Google Workspace CLI): single Rust binary from GitHub Releases, no Node.js
# runtime needed.
# - Releases · googleworkspace/cli
#   https://github.com/googleworkspace/cli/releases
RUN case "${TARGETARCH}" in \
        amd64) GWS_TARGET=x86_64-unknown-linux-gnu ;; \
        arm64) GWS_TARGET=aarch64-unknown-linux-gnu ;; \
        *) echo "Unsupported TARGETARCH for gws: ${TARGETARCH}" >&2; exit 1 ;; \
    esac \
 && curl -O -L "https://github.com/googleworkspace/cli/releases/download/v${GWS_VERSION}/google-workspace-cli-${GWS_TARGET}.tar.gz" \
 && curl -O -L "https://github.com/googleworkspace/cli/releases/download/v${GWS_VERSION}/google-workspace-cli-${GWS_TARGET}.tar.gz.sha256" \
 && sha256sum -c "google-workspace-cli-${GWS_TARGET}.tar.gz.sha256" \
 && tar -xzf "google-workspace-cli-${GWS_TARGET}.tar.gz" -C /usr/local/bin ./gws \
 && mv /usr/local/bin/gws /usr/local/bin/gws-real \
 && chmod +x /usr/local/bin/gws-real \
 && rm -f "google-workspace-cli-${GWS_TARGET}.tar.gz" "google-workspace-cli-${GWS_TARGET}.tar.gz.sha256"
# GCP credential source for gws: activates the claude-code service account's
# static JSON key (Docker secret, minted by gcp-agent-key.sh, mounted at
# /opt/claude-agent-secrets/claude-code-key.json -- see compose.yaml) with
# gcloud, mints a short-lived GCP OAuth token scoped to Drive/Docs from it,
# then execs into the real gws binary (renamed to gws-real above) with that
# token. Installed AT /usr/local/bin/gws itself (shadowing the real binary),
# not under a separate name like gws-agent, so Claude Code calls the bare
# `gws <service> <resource> <method> --params/--json ...` interface exactly
# as documented by `gws --help`/`gws schema`, with credential injection
# invisible to it. See terraform-google-personal's service_accounts.tf for
# the claude-code service account, and CLAUDE.md for the full chain. gcloud
# stays installed above for this token-minting step even though this wrapper
# no longer uses it for WIF impersonation (see the wrapper's own comments).
# A WIF credential-config JSON for the same fallback path may exist locally
# at ./google-wif-cred-config.json on a given host, but it's gitignored, not
# committed (it names this GCP project's number and the claude-code service
# account's email, which the account owner doesn't want in version control,
# even though the file holds no credential itself) -- regenerate it with
# `gcloud iam workload-identity-pools create-cred-config` (see
# terraform-google-personal/service_accounts.tf's comment above the
# claude_code WIF IAM policy binding) if that fallback path is ever revived.
COPY distributions/gws-agent.sh /usr/local/bin/gws
RUN chmod +x /usr/local/bin/gws
# Reason: Security fixes are published to the distribution's security suite (`trixie-security` /
#         `resolute-security`) before the base images (uv / Playwright) are rebuilt, so bumping the
#         base image tag alone does not clear them, and Trivy fails the scan in the meantime.
#         `--only-upgrade` upgrades only the listed packages that are already installed and skips
#         the rest, so the same list works for both the Debian and the Ubuntu base image without
#         installing anything new (e.g. dbus is not in the Debian slim image). This is kept as a
#         separate `apt-get install` from the one at the top, because `--only-upgrade` would also
#         skip the packages that one installs for the first time. Placed at the end of the `base`
#         stage so that every image variant inherits it. Remove each package once the base images
#         ship its fixed version. Every listed name must exist in both distributions' package
#         indexes, otherwise apt fails with `Unable to locate package` even with
#         `--only-upgrade`; Ubuntu-only `libc-gconv-modules-extra` is therefore not listed, and is
#         upgraded along with libc6 instead, since it depends on the exact same libc6 version.
# - CVE-2026-136270 (glibc): 2.41-12+deb13u6 on Debian trixie, 2.43-2ubuntu2.8 on Ubuntu resolute
# - CVE-2026-143951 (dbus):  1.16.2-2ubuntu4.1 on Ubuntu resolute
# - CVE-2026-150246 (shadow: login.defs, passwd): 1:4.17.5-0+deb13u1 on Debian trixie,
#   1:4.17.4-2ubuntu3.2 on Ubuntu resolute
# - CVE-2026-107494, CVE-2026-124709 (openssl: libssl3t64, openssl-provider-legacy):
#   3.5.10-1~deb13u1 on Debian trixie
# Reason: Same as the first `apt-get install` above.
# hadolint ignore=DL3008
RUN apt-get update \
 && apt-get install --only-upgrade --no-install-recommends -y \
    libc6 \
    libc-bin \
    dbus \
    dbus-bin \
    dbus-daemon \
    dbus-session-bus-common \
    dbus-system-bus-common \
    dbus-user-session \
    libdbus-1-3 \
    libssl3t64 \
    login.defs \
    openssl-provider-legacy \
    passwd \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

# Image-specific stages. Selected by `build.target` in compose.yaml (and so by the bake targets).
# The last stage is the default when no target is given, keeping a plain `docker build` producing
# the Python development image as before.

# Reason: This is a special treatment for the Brotli / eMudhra security vulnerabilities reported
#         against the Python of the official Playwright image, not a general policy of tracking
#         the latest Python; revisit it once Ubuntu's own python3 no longer has them.
# Python for the Playwright image: the official image ships Ubuntu's apt `python3`, whose version
# is fixed by the Ubuntu release (e.g. 3.14.4 on resolute) and lags behind upstream patch releases.
# A uv-managed Python is installed instead, and `--default` puts `python` / `python3` into
# /root/.local/bin, which precedes /usr/bin in PATH, so both direct calls and `uv run` use it.
# The Python development image has no system Python at all and keeps letting `uv run` pick the
# version each project requires; the uv-managed Python in it is there only to run git-push-guard.
FROM base AS claude-code-playwright-python
# Pebble is the service manager that Canonical adds to the Ubuntu base image outside of dpkg, so
# apt cannot upgrade it. Nothing in this image runs it, and it is built with Go 1.27.3, whose
# standard library has HIGH vulnerabilities fixed in 1.27.5 (e.g. CVE-2026-97044).
RUN rm -f /usr/bin/pebble
# - Python Releases | Python.org
#   https://www.python.org/downloads/
ARG VERSION_PYTHON
# Never let uv fall back to Ubuntu's /usr/bin/python3.
ENV UV_PYTHON_PREFERENCE=only-managed
RUN uv python install "${VERSION_PYTHON}" --default
# git-push-guard: the PreToolUse hook that managed-settings.json runs as `uvx git-push-guard@<version>`.
# uvx uses an installed tool of the same version without downloading it. Warming the uv cache is not
# enough, since a volume mounted at /root/.cache/uv can hide it. The version is read from
# managed-settings.json, so that the two can't differ. The build fails if the hook is missing there.
# Not in the `base` stage, where uv could pick Ubuntu's python3 for this image.
RUN spec="$(grep -oE 'git-push-guard@[0-9]+\.[0-9]+\.[0-9]+' /etc/claude-code/managed-settings.json)" \
 && uv tool install --no-cache "${spec}"

FROM base AS claude-code-python
# Same as in the stage above. uv also downloads a Python for it, since this image has none.
RUN spec="$(grep -oE 'git-push-guard@[0-9]+\.[0-9]+\.[0-9]+' /etc/claude-code/managed-settings.json)" \
 && uv tool install --no-cache "${spec}"
