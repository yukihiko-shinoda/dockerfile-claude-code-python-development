#!/usr/bin/env sh
# gh credential source: when the token directory of github-app-token-refresher is mounted, runs the real gh
# with the current installation token. The token changes every 30 minutes, so `gh auth login` at container
# start would not be enough. Installed at /usr/local/bin/gh, which comes before /usr/bin/gh in PATH, so
# that callers use the plain `gh` command.
set -eu
token_dir=/opt/github-agent-token
if [ -d "$token_dir" ]; then
  # Stops instead of falling back to another credential, which could have the rights of the owner.
  [ -s "$token_dir/token" ] || { echo "gh: no token in $token_dir; check the log of github-app-token-refresher" >&2; exit 1; }
  token="$(cat "$token_dir/token")"
  # gh reads a different variable for GitHub Enterprise Server. Only the one for GH_HOST is set, so that
  # the token is never sent to another host.
  case "${GH_HOST:-github.com}" in
    github.com | *.ghe.com) export GH_TOKEN="$token" ;;
    *) export GH_ENTERPRISE_TOKEN="$token" ;;
  esac
fi
exec /usr/bin/gh "$@"
