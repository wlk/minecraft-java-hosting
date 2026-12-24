#!/usr/bin/env bash
# Apply compose.yaml, touching only what changed:
#   1. (re)create the containers of servers whose settings or image changed.
#      Nothing changed? Then steps 2 and 4 are skipped and nobody is kicked
#      (unless the proxy's own settings changed)
#   2. stop the lazymc proxy, which stops every server behind it (this kicks
#      everyone): it reads the servers' settings only when it starts
#   3. start the proxy, its Docker API filter and the resource pack server.
#      From here on, players can join every server that did not change
#   4. behind the proxy, boot each changed server, one at a time: start it,
#      wait until it is healthy, stop it. This checks that it still boots,
#      does first-start downloads (maps, mods), and lets the proxy wake it (it
#      only wakes containers that have run before). Servers players are
#      waiting for go first, and one that is in use stays up
#
# Use this instead of a plain `docker compose up -d`: lazymc only puts a
# server to sleep on time if lazymc started it itself or players were on it. A
# server that compose starts while the proxy runs either never sleeps or is
# stopped right away (README: Starting the stack).
#
# Run on the host from the repo directory, or from your machine with
# `scripts/deploy.sh --apply`. Also used by upgrade.sh and the systemd unit.
#
# Usage: scripts/up.sh [--all]
#   --all  boot every server in step 4, changed or not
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

# Servers that failed step 4, space-separated.
UNHEALTHY=""
UNSTOPPED=""
# The server being booted in step 4, if any, and those still to boot, one per line.
BOOTING=""
PENDING=""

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

# Prints the lines of list $1 that are also in list $2, in the order of $1.
common_lines() {
  grep -xF -- "$2" <<<"$1" || true
}

# Prints those of the given servers whose container was created but has never
# run: new or changed ones, and any left over from an interrupted run.
never_started() {
  local created
  created="$(docker compose ps -a --status created --format '{{.Service}}')" ||
    die "docker compose ps failed"
  common_lines "$1" "$created"
}

# Prints the servers players asked the proxy for: it runs one
# `--command --group <server>` process per server it has started for a player
# (check-compose.sh makes sure group and service names match).
requested_servers() {
  local processes
  processes="$(docker compose top "$PROXY" 2>/dev/null || true)"
  sed -nE 's/.* --group ([^ ]+).*/\1/p' <<<"$processes"
}

# Prints the server to boot next: one a player is waiting for, else the first.
next_server() {
  local pending="$1" requested
  requested="$(common_lines "$pending" "$(requested_servers)")"
  head -n 1 <<<"${requested:-$pending}"
}

# True if players are on the server or waiting for it. The proxy then puts it
# to sleep once they leave, although compose started it.
in_use() {
  local service="$1" players
  [[ -z "$(common_lines "$service" "$(requested_servers)")" ]] || return 0
  players="$(docker compose exec -T "$service" rcon-cli list </dev/null 2>/dev/null || true)"
  [[ "$players" == "There are "[1-9]* ]]
}

start_proxy() {
  echo "==> Starting the proxy"
  docker compose up -d --no-deps --wait --wait-timeout "$WAIT_TIMEOUT_SECONDS" \
    "${SUPPORT_SERVICES[@]}" "$PROXY" ||
    die "the proxy or its support services did not become healthy; check \`docker compose logs $PROXY ${SUPPORT_SERVICES[*]}\`"
}

# If the script is interrupted (Ctrl-C, lost ssh connection), do not leave a
# server running that the proxy does not know about: it would never sleep.
clean_up_interrupted_boot() {
  [[ -z "$BOOTING" ]] || docker compose stop "$BOOTING" >/dev/null 2>&1 || true
  [[ -z "$PENDING" ]] ||
    echo "interrupted; players cannot wake these yet, re-run scripts/up.sh: $(xargs <<<"$PENDING")" >&2
}

boot_server() {
  local service="$1"
  BOOTING="$service"
  echo "==> ${service}: starting (waiting up to ${WAIT_TIMEOUT_SECONDS}s for healthy)"
  if ! docker compose up -d --no-deps --wait --wait-timeout "$WAIT_TIMEOUT_SECONDS" "$service"; then
    UNHEALTHY+=" $service"
  elif in_use "$service"; then
    BOOTING=""
    echo "==> ${service}: in use, leaving it up"
    return
  fi
  echo "==> ${service}: putting to sleep"
  docker compose stop "$service" || UNSTOPPED+=" $service"
  BOOTING=""
}

boot_servers() {
  local service
  PENDING="$1"
  trap clean_up_interrupted_boot EXIT
  # Without this, Ctrl-C only moves on to the next server if compose handles
  # the signal itself.
  trap 'exit 130' INT
  while [[ -n "$PENDING" ]]; do
    service="$(next_server "$PENDING")"
    PENDING="$(grep -vxF -- "$service" <<<"$PENDING" || true)"
    boot_server "$service"
  done
}

main() {
  local boot_all=0
  case "$*" in
    "") ;;
    --all) boot_all=1 ;;
    *) die "usage: $0 [--all]" ;;
  esac

  local listing service
  local -a servers=()
  listing="$(server_services)"
  while read -r service; do
    [[ -n "$service" ]] && servers+=("$service")
  done <<<"$listing"
  [[ ${#servers[@]} -gt 0 ]] || die "no servers in compose.yaml"

  local -a problems=()
  echo "==> Recreating changed servers"
  docker compose create "${servers[@]}" ||
    problems+=("could not create every server; see the errors above, then re-run scripts/up.sh")

  local pending="$listing"
  [[ "$boot_all" -ne 0 ]] || pending="$(never_started "$listing")"
  if [[ -n "$pending" ]]; then
    echo "==> Stopping the proxy and every server behind it"
    docker compose stop "$PROXY"
  else
    echo "No server changed: leaving them as they are."
  fi

  start_proxy
  boot_servers "$pending"

  [[ -z "$UNHEALTHY" ]] ||
    problems+=("did not become healthy:${UNHEALTHY}; check \`docker compose logs <server>\`")
  [[ -z "$UNSTOPPED" ]] ||
    problems+=("could not stop:${UNSTOPPED}; the proxy may never put them to sleep, run \`docker compose restart $PROXY\`")
  local unstarted
  unstarted="$(never_started "$listing" | xargs)"
  [[ -z "$unstarted" ]] ||
    problems+=("never started: ${unstarted}; players cannot wake these, re-run scripts/up.sh")
  docker compose ps -a

  if [[ ${#problems[@]} -gt 0 ]]; then
    printf 'error: %s\n' "${problems[@]}" >&2
    exit 2
  fi
  echo "Done. Sleeping servers wake when a player joins."
}

main "$@"
