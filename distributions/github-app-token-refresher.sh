#!/usr/bin/env sh
# Keeps a fresh GitHub App installation token in /opt/github-agent-token/token, so that an AI agent
# acts as the App instead of as the owner of a personal access token.
#
# Run this in a container of its own, sharing only the token directory with the container of the
# agent: the private key can issue tokens forever, for every repository and permission of the App,
# while a token expires after 1 hour and covers only GITHUB_APP_REPOSITORIES.
#
# Environment variables:
#   GITHUB_APP_CLIENT_ID     Client ID of the App
#   GITHUB_APP_OWNER         Account that owns the repositories
#   GITHUB_APP_REPOSITORIES  Names of the repositories without the owner, separated by spaces
#   GH_HOST                  GitHub host, github.com by default. Set the same value in the container of the
#                            agent, which sends the token to that host.
# Secret:
#   /run/secrets/github_app_private_key  Private key of the App (PEM)
# Option:
#   --once  Generate a single token and exit
set -eu
: "${GITHUB_APP_CLIENT_ID:?}" "${GITHUB_APP_OWNER:?}" "${GITHUB_APP_REPOSITORIES:?}"
key_file="${GITHUB_APP_PRIVATE_KEY_FILE:-/run/secrets/github_app_private_key}"
token_dir="${GITHUB_APP_TOKEN_DIR:-/opt/github-agent-token}"
gh_host="${GH_HOST:-github.com}"
case "$gh_host" in
  github.com | *.ghe.com) api="https://api.$gh_host" ;;
  *) api="https://$gh_host/api/v3" ;; # GitHub Enterprise Server
esac
refresh_interval=1800
retry_interval=60

base64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

create_jwt() {
  now=$(date +%s)
  header=$(printf '{"alg":"RS256","typ":"JWT"}' | base64url)
  # Issued 60 seconds in the past, as GitHub recommends against clock drift. The maximum is 10 minutes.
  payload=$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) "$GITHUB_APP_CLIENT_ID" | base64url)
  signature=$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -sign "$key_file" -binary | base64url)
  [ -n "$signature" ] || return 1
  printf '%s.%s.%s' "$header" "$payload" "$signature"
}

# Usage: request <JWT> <path> [<JSON body>]
request() {
  # The JWT goes through stdin, because command line arguments are visible in the process list.
  printf 'header = "Authorization: Bearer %s"\n' "$1" \
    | curl -sS --max-time 30 -K - -H 'Accept: application/vnd.github+json' ${3:+--data "$3"} "$api$2"
}

fail() {
  echo "github-app-token-refresher: $1" >&2
  return 1
}

generate_token() {
  jwt=$(create_jwt) || { fail 'cannot sign with the private key'; return 1; }
  # Unquoted on purpose: split the names at spaces.
  # shellcheck disable=SC2086
  set -- $GITHUB_APP_REPOSITORIES
  response=$(request "$jwt" "/repos/$GITHUB_APP_OWNER/$1/installation") || { fail 'cannot reach GitHub'; return 1; }
  installation_id=$(printf '%s' "$response" | grep -oE '"id": *[0-9]+' | head -n 1 | grep -oE '[0-9]+') \
    || { fail "cannot find the installation: $response"; return 1; }
  names=$(printf '"%s",' "$@")
  response=$(request "$jwt" "/app/installations/$installation_id/access_tokens" "{\"repositories\":[${names%,}]}") \
    || { fail 'cannot reach GitHub'; return 1; }
  token=$(printf '%s' "$response" | grep -oE '"token": *"[^"]+"' | head -n 1 | sed -E 's/.*"([^"]+)"$/\1/')
  # The response is safe to print here, since it has no token.
  [ -n "$token" ] || { fail "cannot create a token: $response"; return 1; }
  # Renamed into place, so that a reader never sees a partly written token.
  (umask 077 && printf '%s' "$token" > "$token_dir/.token.new") && mv "$token_dir/.token.new" "$token_dir/token" \
    || { fail "cannot write to $token_dir"; return 1; }
  echo "github-app-token-refresher: generated a token for $GITHUB_APP_REPOSITORIES"
}

if [ "${1:-}" = --once ]; then
  generate_token
  exit
fi

trap 'exit 0' TERM INT
next=0
while :; do
  # Compares the wall clock every minute instead of sleeping for the whole interval: `sleep` does not
  # count the time while the host is suspended, so the token could stay expired after a resume.
  if [ "$(date +%s)" -ge "$next" ]; then
    if generate_token; then next=$(($(date +%s) + refresh_interval)); else next=$(($(date +%s) + retry_interval)); fi
  fi
  # In the background, so that the trap runs at once when the container stops.
  sleep 60 &
  wait $!
done
