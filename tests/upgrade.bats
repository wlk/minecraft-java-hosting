#!/usr/bin/env bats
# Tests for scripts/upgrade.sh (docker is stubbed).

load helpers

setup() {
  setup_stubs
  export STUB_RUNNING="minecraft-przetrwanie pvp"
}

@test "stops, pulls, then boots every server through up.sh, changed or not" {
  run "$REPO_ROOT/scripts/upgrade.sh"

  [ "$status" -eq 0 ]
  run grep -oE 'compose (stop|pull|up .* (lazymc|minecraft-przetrwanie|pvp)$)' "$STUB_LOG"
  [ "$output" = "compose stop
compose pull
compose stop
compose up -d --no-deps --wait --wait-timeout 1800 docker-api packs lazymc
compose up -d --no-deps --wait --wait-timeout 1800 minecraft-przetrwanie
compose stop
compose up -d --no-deps --wait --wait-timeout 1800 pvp
compose stop" ]
}

@test "removes dangling images once the servers are back" {
  run "$REPO_ROOT/scripts/upgrade.sh"

  [ "$status" -eq 0 ]
  run grep -oE 'compose up .* pvp$|image prune -f' "$STUB_LOG"
  [ "$output" = $'compose up -d --no-deps --wait --wait-timeout 1800 pvp\nimage prune -f' ]
}

@test "still succeeds when removing old images fails" {
  export STUB_PRUNE_EXIT=1

  run "$REPO_ROOT/scripts/upgrade.sh"

  [ "$status" -eq 0 ]
  assert_output_contains "warning: could not remove old images"
}

@test "refuses to upgrade while players are online" {
  export STUB_PLAYERS=2

  run "$REPO_ROOT/scripts/upgrade.sh"

  [ "$status" -eq 1 ]
  assert_output_contains "pvp: 2 player(s) online"
  assert_output_contains "--force"
  refute_called "compose stop"
}

@test "--force upgrades even with players online" {
  export STUB_PLAYERS=2

  run "$REPO_ROOT/scripts/upgrade.sh" --force

  [ "$status" -eq 0 ]
  # Stops right away, without asking the servers who is online.
  [ "$(head -n 1 "$STUB_LOG")" = "docker compose stop" ]
  assert_called "compose pull"
}

@test "restarts servers on old images when pull fails" {
  export STUB_PULL_EXIT=1

  run "$REPO_ROOT/scripts/upgrade.sh"

  [ "$status" -eq 1 ]
  assert_called "compose up -d --no-deps --wait --wait-timeout 1800 pvp"
  assert_output_contains "previous images"
}

@test "fails when servers do not become healthy" {
  export STUB_UP_EXIT=1

  run "$REPO_ROOT/scripts/upgrade.sh"

  [ "$status" -eq 1 ]
  assert_output_contains "did not become healthy"
  refute_called "image prune"
}

@test "passes the wait timeout to compose" {
  export WAIT_TIMEOUT_SECONDS=42

  run "$REPO_ROOT/scripts/upgrade.sh"

  [ "$status" -eq 0 ]
  assert_called "compose up -d --no-deps --wait --wait-timeout 42 pvp"
}

@test "rejects unknown arguments" {
  run "$REPO_ROOT/scripts/upgrade.sh" --bogus

  [ "$status" -eq 1 ]
  assert_output_contains "usage:"
  refute_called "compose stop"
}
