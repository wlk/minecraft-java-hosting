#!/usr/bin/env bash
# One-off migration from the old per-server layout:
#   ~/<server>/docker-compose.yml
#   ~/<server>/data/
# to the single Compose project in this repo:
#   ~/minecraft-data/<server>/
#
# For each server it stops the old Compose stack (graceful, world is saved),
# verifies no container still uses the data, moves the data directory, and
# parks the old compose dir under ~/minecraft-legacy.
#
# The Cobblemon servers were once spelled "coblemon". Their old dirs keep that
# name; their data moves to the new name. If a host was already migrated under
# the old spelling (~/minecraft-data/coblemon-*), this stops and removes those
# containers and renames the data dirs.
# Safe to re-run after an interruption: finished steps are skipped.
# It does NOT start the new stack; run `docker compose up -d` afterwards.
#
# Usage: scripts/migrate-data.sh [--dry-run]
set -euo pipefail

# Services in compose.yaml, as `<service>` or, when the server's old
# directory has another name, `<service>:<old name>`.
readonly SERVERS=(
  minecraft-przetrwanie
  minecraft-kreatywny
  cobblemon-przetrwanie:coblemon-przetrwanie
  cobblemon-kreatywny:coblemon-kreatywny
  redstone
  pvp
)
# Old compose dirs with no data that are not part of the new project.
readonly OBSOLETE=(minecraft-sodium)

readonly OLD_ROOT="${OLD_ROOT:-$HOME}"
readonly DATA_ROOT="${DATA_ROOT:-$HOME/minecraft-data}"
readonly LEGACY_ROOT="${LEGACY_ROOT:-$HOME/minecraft-legacy}"
readonly STOP_TIMEOUT_SECONDS=60
# Matches `name:` in compose.yaml.
readonly COMPOSE_PROJECT=minecraft
# Matches the longest stop_grace_period in compose.yaml (Cobblemon).
readonly RENAMED_STOP_TIMEOUT_SECONDS=120

DRY_RUN=0

die() {
  echo "error: $*" >&2
  exit 1
}

run() {
  echo "+ $*"
  if [[ "$DRY_RUN" -eq 0 ]]; then
    "$@"
  fi
}

# Fail if any running container bind-mounts the given host path.
assert_not_mounted() {
  local path="$1" ids mounts
  [[ "$DRY_RUN" -eq 0 ]] || return 0
  ids="$(docker ps -q)"
  [[ -n "$ids" ]] || return 0
  # Not piped into `grep -q`: with pipefail, grep exiting on the first match
  # can fail the pipeline and hide the mount.
  # shellcheck disable=SC2086 # word splitting of container ids is intended
  mounts="$(docker inspect --format '{{range .Mounts}}{{.Source}}{{"\n"}}{{end}}' $ids)"
  if grep -Fxq "$path" <<<"$mounts"; then
    die "a running container still mounts $path; refusing to move it"
  fi
}

service_name() {
  echo "${1%%:*}"
}

# The old directory name of a SERVERS entry; the service name if it has none.
old_name() {
  echo "${1#*:}"
}

device_of() {
  stat -c %d "$1" 2>/dev/null || stat -f %d "$1"  # GNU, then BSD/macOS
}

# Moving within one filesystem is an instant rename; across filesystems it is
# a slow copy+delete that can leave a half-moved world if interrupted.
assert_same_filesystem() {
  local src_dev dst_dev
  src_dev="$(device_of "$OLD_ROOT")"
  dst_dev="$(device_of "$(dirname "$DATA_ROOT")")"
  [[ "$src_dev" == "$dst_dev" ]] || die "$OLD_ROOT and $DATA_ROOT are on different filesystems"
}

# Data migrated under a server's old name, if it has one: ~/minecraft-data/<old name>.
misnamed_data_dir() {
  local name="$1" old="$2"
  [[ "$old" != "$name" && -d "$DATA_ROOT/$old" ]] && echo "$DATA_ROOT/$old"
  return 0
}

# Each server must be in a state this script knows how to continue from.
preflight_server() {
  local name old old_dir target misnamed
  name="$(service_name "$1")"
  old="$(old_name "$1")"
  old_dir="$OLD_ROOT/$old"
  target="$DATA_ROOT/$name"
  misnamed="$(misnamed_data_dir "$name" "$old")"
  if [[ -d "$old_dir/data" ]]; then
    [[ -f "$old_dir/docker-compose.yml" ]] || die "missing $old_dir/docker-compose.yml"
    [[ ! -e "$target" ]] || die "both $old_dir/data and $target exist; resolve manually"
    [[ -z "$misnamed" ]] || die "both $old_dir/data and $misnamed exist; resolve manually"
  elif [[ -n "$misnamed" ]]; then
    [[ ! -e "$target" ]] || die "both $misnamed and $target exist; resolve manually"
  elif [[ ! -d "$target" ]]; then
    die "no data for $name in $old_dir/data or $target"
  fi
  if [[ -d "$old_dir" && -e "$LEGACY_ROOT/$old" ]]; then
    die "legacy target already exists: $LEGACY_ROOT/$old"
  fi
}

preflight() {
  command -v docker >/dev/null || die "docker not found"
  assert_same_filesystem
  local entry name
  for entry in "${SERVERS[@]}"; do
    preflight_server "$entry"
  done
  for name in "${OBSOLETE[@]}"; do
    [[ ! -e "$OLD_ROOT/$name/data" ]] || die "$OLD_ROOT/$name has data; handle it manually"
  done
}

stop_old_stack() {
  local old_dir="$1"
  if [[ -f "$old_dir/docker-compose.yml" ]]; then
    run docker compose -f "$old_dir/docker-compose.yml" down --timeout "$STOP_TIMEOUT_SECONDS"
  fi
}

archive_old_dir() {
  local name="$1"
  if [[ -d "$OLD_ROOT/$name" ]]; then
    run mv "$OLD_ROOT/$name" "$LEGACY_ROOT/$name"
  fi
}

# Stops and removes this project's containers for a service that compose.yaml
# no longer has. Compose would leave them running as orphans, holding the port.
remove_renamed_service() {
  local service="$1" ids
  ids="$(docker ps -aq \
    --filter "label=com.docker.compose.project=$COMPOSE_PROJECT" \
    --filter "label=com.docker.compose.service=$service")"
  [[ -n "$ids" ]] || return 0
  # shellcheck disable=SC2086 # word splitting of container ids is intended
  run docker stop --time "$RENAMED_STOP_TIMEOUT_SECONDS" $ids
  # shellcheck disable=SC2086
  run docker rm $ids
}

migrate_server() {
  local name old old_dir misnamed
  name="$(service_name "$1")"
  old="$(old_name "$1")"
  old_dir="$OLD_ROOT/$old"
  misnamed="$(misnamed_data_dir "$name" "$old")"
  echo "==> $name"
  stop_old_stack "$old_dir"
  # Even when the data was already renamed, old containers may still hold the port.
  [[ "$old" == "$name" ]] || remove_renamed_service "$old"
  if [[ -d "$old_dir/data" ]]; then
    assert_not_mounted "$old_dir/data"
    run mv "$old_dir/data" "$DATA_ROOT/$name"
  elif [[ -n "$misnamed" ]]; then
    assert_not_mounted "$misnamed"
    run mv "$misnamed" "$DATA_ROOT/$name"
  else
    echo "    data already at $DATA_ROOT/$name"
  fi
  archive_old_dir "$old"
}

archive_obsolete() {
  local name
  for name in "${OBSOLETE[@]}"; do
    [[ -d "$OLD_ROOT/$name" ]] || continue
    echo "==> $name (obsolete, archiving)"
    stop_old_stack "$OLD_ROOT/$name"
    archive_old_dir "$name"
  done
}

main() {
  case "${1:-}" in
    "") ;;
    --dry-run) DRY_RUN=1 ;;
    *) die "usage: $0 [--dry-run]" ;;
  esac

  preflight
  run mkdir -p "$DATA_ROOT" "$LEGACY_ROOT"

  local entry
  for entry in "${SERVERS[@]}"; do
    migrate_server "$entry"
  done
  archive_obsolete

  echo
  echo "Done. Start the new stack from the repo directory:"
  echo "  docker compose up -d && docker compose ps"
}

main "$@"
