#!/usr/bin/env bash
# Start every server once, then hand them to the lazymc proxy asleep:
#   1. stop the proxy (it stops every running server on the way out)
#   2. start the servers one by one and wait until they are healthy: checks
#      that each still boots and does first-start downloads (maps, mods)
#   3. stop the servers again
#   4. start the proxy and its Docker API filter; from now on a server starts
#      when a player joins it
#
# Use this instead of a plain `docker compose up -d`: lazymc only puts a
# server to sleep on time if lazymc started it itself. A server that compose
# starts while the proxy runs either never sleeps or is stopped right away
# (README: Starting the stack). This kicks every player.
#
# Run on the host from the repo directory, or from your machine with
# `scripts/deploy.sh --apply`. Also used by upgrade.sh and the systemd unit.
#
# Usage: scripts/up.sh
#
# Exit status: 0 all good; 2 the proxy is up but some servers failed (they
# stay reachable where possible); 1 anything else.
#
# Env:
#   WAIT_TIMEOUT_SECONDS  how long to wait for servers to report healthy (default 1800)
set -euo pipefail

cd "$(dirname "$0")/.."

readonly WAIT_TIMEOUT_SECONDS="${WAIT_TIMEOUT_SECONDS:-1800}"
readonly PROXY=lazymc
readonly DOCKER_API_FILTER=docker-api

die() {
  echo "error: $*" >&2
  exit 1
}

# Prints the services that are Minecraft servers, one per line.
server_services() {
  local services service
  services="$(docker compose config --services)" || die "docker compose config failed"
  while read -r service; do
    if [[ -n "$service" && "$service" != "$PROXY" && "$service" != "$DOCKER_API_FILTER" ]]; then
      echo "$service"
    fi
  done <<<"$services"
}

main() {
  [[ $# -eq 0 ]] || die "usage: $0"

  local -a servers=()
  local service listing
  listing="$(server_services)"
  while read -r service; do
    [[ -n "$service" ]] && servers+=("$service")
  done <<<"$listing"
  [[ ${#servers[@]} -gt 0 ]] || die "no servers in compose.yaml"

  echo "==> Stopping the proxy and every server behind it"
  docker compose stop "$PROXY"

  local -a problems=()
  echo "==> Starting servers one by one (waiting up to ${WAIT_TIMEOUT_SECONDS}s for healthy)"
  if ! docker compose up -d --wait --wait-timeout "$WAIT_TIMEOUT_SECONDS" "${servers[@]}"; then
    problems+=("servers did not all become healthy; check \`docker compose logs\`")
  fi

  echo "==> Putting servers to sleep"
  if ! docker compose stop "${servers[@]}"; then
    problems+=("could not stop all servers; the proxy may not track the ones still running")
  fi

  # The proxy only wakes containers that have run before.
  local never_started
  never_started="$(docker compose ps -a --status created --format '{{.Service}}' | xargs)"
  if [[ -n "$never_started" ]]; then
    problems+=("never started: ${never_started}; players cannot wake these, re-run scripts/up.sh")
  fi

  # Start the proxy even if some servers failed, so the others stay reachable.
  echo "==> Starting the proxy"
  docker compose up -d --no-deps --wait --wait-timeout "$WAIT_TIMEOUT_SECONDS" \
    "$DOCKER_API_FILTER" "$PROXY" ||
    die "the proxy did not become healthy; check \`docker compose logs $PROXY $DOCKER_API_FILTER\`"
  docker compose ps -a

  if [[ ${#problems[@]} -gt 0 ]]; then
    printf 'error: %s\n' "${problems[@]}" >&2
    exit 2
  fi
  echo "All servers are asleep; they wake when a player joins."
}

main "$@"
