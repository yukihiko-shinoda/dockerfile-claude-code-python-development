#!/usr/bin/env bash
# Smoke checks shared by every image variant built from the Dockerfile.
# Run from compose.test.yaml; the repository is bind-mounted, so no COPY into the image is needed.
# -x prints each command, so a CI failure log shows exactly which check failed.
set -euxo pipefail

# Claude Code and uv
claude --version
uv --version
uvx --version

# Packages Claude Code and its sandbox depend on
ps -p $$ > /dev/null
bwrap --version
socat -V > /dev/null

# Managed settings: present and readable by non-root users (ADD defaults remote files to 0600)
test "$(stat -c %a /etc/claude-code/managed-settings.json)" = 644

# The git push hook of managed-settings.json runs from the installed tool, without downloading it.
# The cache is empty, so that an earlier download in the uv-cache volume can't hide a missing tool.
(
  spec=$(grep -oE 'git-push-guard@[0-9]+\.[0-9]+\.[0-9]+' /etc/claude-code/managed-settings.json)
  cache=$(mktemp -d)
  trap 'rm -rf "$cache"' EXIT
  hook() {
    printf '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"%s"}}' "$1" \
      | UV_CACHE_DIR="$cache" uvx --offline "$spec"
  }
  hook 'git push --force' | grep '"deny"'
  output=$(hook 'git push origin HEAD')
  test -z "$output"
)

# Git, GitHub CLI and credential helper
git --version
gh --version
test -x /usr/local/bin/git-agent-credential-helper
test "$(command -v gh)" = /usr/local/bin/gh
test -x /usr/local/bin/github-app-token-refresher
openssl version
# With the token directory mounted, the token is used, and a missing one never falls back.
(
  dir=/opt/github-agent-token
  mkdir "$dir"
  trap 'rm -rf "$dir"' EXIT
  git-agent-credential-helper get | grep '^quit=1$'
  if gh auth token; then echo 'gh ran without a token' >&2; exit 1; fi
  echo dummy > "$dir/token"
  git-agent-credential-helper get | grep '^password=dummy$'
  test "$(gh auth token)" = dummy
)

# Global git secret-scanning hooks
test "$(git config --system core.hooksPath)" = /usr/local/share/git-hooks
# grep without -q: an early exit could SIGPIPE `git secrets` and fail under pipefail
git secrets --list | grep AKIA > /dev/null
betterleaks version
# The pre-commit hook passes a clean change, and blocks a secret both in text and inside an archive.
# The token is generated here, so that no secret-like string is committed to this repository.
(
  repo=$(mktemp -d)
  trap 'rm -rf "$repo"' EXIT
  cd "$repo"
  git init --quiet .
  hook=/usr/local/share/git-hooks/pre-commit
  echo hello > clean.txt
  git add clean.txt
  "$hook"
  echo "GITHUB_TOKEN=ghp_$(sha256sum /proc/sys/kernel/random/uuid | cut -c1-36)" > secret.env
  git add secret.env
  if "$hook"; then echo 'pre-commit hook missed a secret in text' >&2; exit 1; fi
  tar -czf secret.tar.gz secret.env
  git rm --quiet --cached secret.env
  git add secret.tar.gz
  if "$hook"; then echo 'pre-commit hook missed a secret in an archive' >&2; exit 1; fi
)

# Google Cloud CLI and gws
# gws-real rather than the gws wrapper, which needs a service account key secret to mint a token
gcloud --version
gws-real --version
