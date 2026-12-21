#!/usr/bin/env bash
# Start every server once, then hand them to the lazymc proxy asleep:
#   1. stop the proxy (it stops every running server on the way out)
#   2. for each server: start it alone, wait until it is healthy, stop it.
#      This checks that each still boots and does first-start downloads
#      (maps, mods), with only one server in memory at a time
#   3. start the proxy, its Docker API filter and the resource pack server;
#      from now on a server starts when a player joins it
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
# stay reachable where possible); 1 anything else, including the proxy or a
# support service not coming up.
#
# Env:
#   WAIT_TIMEOUT_SECONDS  how long to wait for each server to report healthy (default 1800)
set -euo pipefail

cd "$(dirname "$0")/.."

readonly WAIT_TIMEOUT_SECONDS="${WAIT_TIMEOUT_SECONDS:-1800}"
readonly PROXY=lazymc
# Always-on services next to the proxy; everything else is a server.
readonly SUPPORT_SERVICES=(docker-api packs)

die() {
  echo "error: $*" >&2
  exit 1
}

is_server() {
  local service="$1" other
  [[ -n "$service" && "$service" != "$PROXY" ]] || return 1
  for other in "${SUPPORT_SERVICES[@]}"; do
    [[ "$service" != "$other" ]] || return 1
  done
}

# Prints the services that are Minecraft servers, one per line.
server_services() {
  local services service
  services="$(docker compose config --services)" || die "docker compose config failed"
  while read -r service; do
    if is_server "$service"; then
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

  local unhealthy="" unstopped=""
  for service in "${servers[@]}"; do
    echo "==> ${service}: starting (waiting up to ${WAIT_TIMEOUT_SECONDS}s for healthy)"
    docker compose up -d --no-deps --wait --wait-timeout "$WAIT_TIMEOUT_SECONDS" "$service" ||
      unhealthy+=" $service"
    echo "==> ${service}: putting to sleep"
    docker compose stop "$service" || unstopped+=" $service"
  done

  local -a problems=()
  [[ -z "$unhealthy" ]] ||
    problems+=("did not become healthy:${unhealthy}; check \`docker compose logs <server>\`")
  [[ -z "$unstopped" ]] ||
    problems+=("could not stop:${unstopped}; the proxy may not track them")
  # The proxy only wakes containers that have run before.
  local never_started
  never_started="$(docker compose ps -a --status created --format '{{.Service}}' | xargs)"
  [[ -z "$never_started" ]] ||
    problems+=("never started: ${never_started}; players cannot wake these, re-run scripts/up.sh")

  # Start the proxy even if some servers failed, so the others stay reachable.
  echo "==> Starting the proxy"
  docker compose up -d --no-deps --wait --wait-timeout "$WAIT_TIMEOUT_SECONDS" \
    "${SUPPORT_SERVICES[@]}" "$PROXY" ||
    die "the proxy or its support services did not become healthy; check \`docker compose logs $PROXY ${SUPPORT_SERVICES[*]}\`"
  docker compose ps -a

  if [[ ${#problems[@]} -gt 0 ]]; then
    printf 'error: %s\n' "${problems[@]}" >&2
    exit 2
  fi
  echo "All servers are asleep; they wake when a player joins."
}

main "$@"
