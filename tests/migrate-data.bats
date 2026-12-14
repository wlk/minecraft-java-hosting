#!/usr/bin/env bats
# Tests for scripts/migrate-data.sh (docker is stubbed; directories are real,
# under a temp home).

load helpers

setup() {
  setup_stubs
  # Servers whose old directory has the same name as the service.
  SAME_NAME=(minecraft-przetrwanie minecraft-kreatywny redstone pvp)
  export OLD_ROOT="$BATS_TEST_TMPDIR/home"
  export DATA_ROOT="$OLD_ROOT/minecraft-data"
  export LEGACY_ROOT="$OLD_ROOT/minecraft-legacy"
  mkdir -p "$OLD_ROOT"
}

# Old per-directory layout: ~/<dir>/docker-compose.yml and ~/<dir>/data.
# A marker file named after <dir> shows where the data ends up.
make_old_server() {
  mkdir -p "$OLD_ROOT/$1/data"
  touch "$OLD_ROOT/$1/docker-compose.yml" "$OLD_ROOT/$1/data/world-of-$1"
}

# Already migrated: ~/minecraft-data/<dir>.
make_migrated_server() {
  mkdir -p "$DATA_ROOT/$1"
  touch "$DATA_ROOT/$1/world-of-$1"
}

@test "moves old coblemon-* dirs to cobblemon-* data dirs" {
  for name in "${SAME_NAME[@]}" coblemon-przetrwanie coblemon-kreatywny; do
    make_old_server "$name"
  done

  run "$REPO_ROOT/scripts/migrate-data.sh"

  [ "$status" -eq 0 ]
  [ -f "$DATA_ROOT/cobblemon-przetrwanie/world-of-coblemon-przetrwanie" ]
  [ -f "$DATA_ROOT/cobblemon-kreatywny/world-of-coblemon-kreatywny" ]
  [ -f "$DATA_ROOT/pvp/world-of-pvp" ]
  [ ! -e "$DATA_ROOT/coblemon-przetrwanie" ]
  [ -f "$LEGACY_ROOT/coblemon-przetrwanie/docker-compose.yml" ]
  assert_called "docker compose -f $OLD_ROOT/coblemon-przetrwanie/docker-compose.yml down"
}

@test "renames data migrated as coblemon-* and removes its containers" {
  export STUB_PS_IDS="c0ffee"
  for name in "${SAME_NAME[@]}" coblemon-przetrwanie coblemon-kreatywny; do
    make_migrated_server "$name"
  done

  run "$REPO_ROOT/scripts/migrate-data.sh"

  [ "$status" -eq 0 ]
  [ -f "$DATA_ROOT/cobblemon-przetrwanie/world-of-coblemon-przetrwanie" ]
  [ -f "$DATA_ROOT/cobblemon-kreatywny/world-of-coblemon-kreatywny" ]
  [ ! -e "$DATA_ROOT/coblemon-przetrwanie" ]
  assert_called "--filter label=com.docker.compose.project=minecraft"
  assert_called "--filter label=com.docker.compose.service=coblemon-przetrwanie"
  assert_called "docker stop --time 120 c0ffee"
  assert_called "docker rm c0ffee"
}

@test "does nothing when every server is already migrated" {
  for name in "${SAME_NAME[@]}" cobblemon-przetrwanie cobblemon-kreatywny; do
    make_migrated_server "$name"
  done

  run "$REPO_ROOT/scripts/migrate-data.sh"

  [ "$status" -eq 0 ]
  assert_output_contains "data already at $DATA_ROOT/cobblemon-przetrwanie"
  refute_called "docker stop"
  refute_called "compose -f"
}

@test "--dry-run prints the moves and changes nothing" {
  for name in "${SAME_NAME[@]}" coblemon-przetrwanie coblemon-kreatywny; do
    make_old_server "$name"
  done

  run "$REPO_ROOT/scripts/migrate-data.sh" --dry-run

  [ "$status" -eq 0 ]
  assert_output_contains "+ mv $OLD_ROOT/coblemon-przetrwanie/data $DATA_ROOT/cobblemon-przetrwanie"
  [ -f "$OLD_ROOT/coblemon-przetrwanie/data/world-of-coblemon-przetrwanie" ]
  [ ! -e "$DATA_ROOT" ]
  refute_called "compose -f"
}

@test "refuses when both spellings have data" {
  for name in "${SAME_NAME[@]}" coblemon-przetrwanie cobblemon-przetrwanie coblemon-kreatywny; do
    make_migrated_server "$name"
  done

  run "$REPO_ROOT/scripts/migrate-data.sh"

  [ "$status" -eq 1 ]
  assert_output_contains "both $DATA_ROOT/coblemon-przetrwanie and $DATA_ROOT/cobblemon-przetrwanie exist"
  [ -f "$DATA_ROOT/coblemon-przetrwanie/world-of-coblemon-przetrwanie" ]
  refute_called "docker stop"
}

@test "refuses to move data a running container still mounts" {
  export STUB_PS_IDS="c0ffee"
  export STUB_MOUNTS="$DATA_ROOT/coblemon-przetrwanie"
  for name in "${SAME_NAME[@]}" coblemon-przetrwanie coblemon-kreatywny; do
    make_migrated_server "$name"
  done

  run "$REPO_ROOT/scripts/migrate-data.sh"

  [ "$status" -eq 1 ]
  assert_output_contains "still mounts $DATA_ROOT/coblemon-przetrwanie"
  [ -f "$DATA_ROOT/coblemon-przetrwanie/world-of-coblemon-przetrwanie" ]
  [ ! -e "$DATA_ROOT/cobblemon-przetrwanie" ]
}

@test "removes old coblemon-* containers when the data was already renamed" {
  export STUB_PS_IDS="c0ffee"
  for name in "${SAME_NAME[@]}" cobblemon-przetrwanie cobblemon-kreatywny; do
    make_migrated_server "$name"
  done

  run "$REPO_ROOT/scripts/migrate-data.sh"

  [ "$status" -eq 0 ]
  assert_called "--filter label=com.docker.compose.service=coblemon-kreatywny"
  assert_called "docker stop --time 120 c0ffee"
  assert_called "docker rm c0ffee"
}

@test "--dry-run on a host migrated as coblemon-* changes nothing" {
  export STUB_PS_IDS="c0ffee"
  for name in "${SAME_NAME[@]}" coblemon-przetrwanie coblemon-kreatywny; do
    make_migrated_server "$name"
  done

  run "$REPO_ROOT/scripts/migrate-data.sh" --dry-run

  [ "$status" -eq 0 ]
  assert_output_contains "+ docker stop --time 120 c0ffee"
  assert_output_contains "+ mv $DATA_ROOT/coblemon-przetrwanie $DATA_ROOT/cobblemon-przetrwanie"
  refute_called "docker stop"
  [ -f "$DATA_ROOT/coblemon-przetrwanie/world-of-coblemon-przetrwanie" ]
}

@test "refuses when an old dir and migrated coblemon-* data both exist" {
  for name in "${SAME_NAME[@]}" coblemon-przetrwanie coblemon-kreatywny; do
    make_old_server "$name"
  done
  make_migrated_server coblemon-przetrwanie

  run "$REPO_ROOT/scripts/migrate-data.sh"

  [ "$status" -eq 1 ]
  assert_output_contains "both $OLD_ROOT/coblemon-przetrwanie/data and $DATA_ROOT/coblemon-przetrwanie exist"
  refute_called "compose -f"
}

@test "refuses to archive an old dir over an existing legacy dir" {
  for name in "${SAME_NAME[@]}" coblemon-przetrwanie coblemon-kreatywny; do
    make_migrated_server "$name"
  done
  mkdir -p "$OLD_ROOT/coblemon-przetrwanie" "$LEGACY_ROOT/coblemon-przetrwanie"

  run "$REPO_ROOT/scripts/migrate-data.sh"

  [ "$status" -eq 1 ]
  assert_output_contains "legacy target already exists: $LEGACY_ROOT/coblemon-przetrwanie"
  [ -f "$DATA_ROOT/coblemon-przetrwanie/world-of-coblemon-przetrwanie" ]
}
