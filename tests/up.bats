#!/usr/bin/env bats
# Tests for scripts/up.sh (docker is stubbed).

load helpers

setup() {
  setup_stubs
}

# The compose calls up.sh made that change containers, in order.
compose_calls() {
  grep -oE 'compose (create|stop|up) .*' "$STUB_LOG"
}

@test "leaves everything running when nothing changed" {
  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 0 ]
  assert_output_contains "No server changed"
  run compose_calls
  [ "$output" = "compose create minecraft-przetrwanie pvp
compose up -d --no-deps --wait --wait-timeout 1800 docker-api packs lazymc" ]
}

@test "restarts the proxy first, then boots only the changed servers" {
  export STUB_CHANGED=pvp

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 0 ]
  run compose_calls
  [ "$output" = "compose create minecraft-przetrwanie pvp
compose stop lazymc
compose up -d --no-deps --wait --wait-timeout 1800 docker-api packs lazymc
compose up -d --no-deps --wait --wait-timeout 1800 pvp
compose stop pvp" ]
}

@test "--all boots every server one at a time, even with no changes" {
  run "$REPO_ROOT/scripts/up.sh" --all

  [ "$status" -eq 0 ]
  run compose_calls
  [ "$output" = "compose create minecraft-przetrwanie pvp
compose stop lazymc
compose up -d --no-deps --wait --wait-timeout 1800 docker-api packs lazymc
compose up -d --no-deps --wait --wait-timeout 1800 minecraft-przetrwanie
compose stop minecraft-przetrwanie
compose up -d --no-deps --wait --wait-timeout 1800 pvp
compose stop pvp" ]
}

@test "boots a server a player is waiting for first, and leaves it up" {
  export STUB_CHANGED="minecraft-przetrwanie pvp" STUB_REQUESTED=pvp

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 0 ]
  assert_output_contains "pvp: in use, leaving it up"
  refute_called "compose stop pvp"
  run grep -oE 'compose up .* (minecraft-przetrwanie|pvp)$' "$STUB_LOG"
  [ "$output" = "compose up -d --no-deps --wait --wait-timeout 1800 pvp
compose up -d --no-deps --wait --wait-timeout 1800 minecraft-przetrwanie" ]
}

@test "does not stop a server that players joined during its check" {
  export STUB_CHANGED=pvp STUB_PLAYERS=1

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 0 ]
  refute_called "compose stop pvp"
}

@test "stops a server that failed its check even if a player is waiting" {
  export STUB_CHANGED=pvp STUB_REQUESTED=pvp STUB_UP_FAIL=pvp

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 2 ]
  assert_called "compose stop pvp"
}

@test "stops the server it was booting when interrupted" {
  export STUB_CHANGED="minecraft-przetrwanie pvp" STUB_INTERRUPT=minecraft-przetrwanie

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -ne 0 ]
  [ "$(tail -n 1 "$STUB_LOG")" = "docker compose stop minecraft-przetrwanie" ]
  assert_output_contains "interrupted; players cannot wake these yet, re-run scripts/up.sh: pvp"
}

@test "Ctrl-C aborts even when compose handles it and exits normally" {
  export STUB_CHANGED="minecraft-przetrwanie pvp"
  export STUB_INTERRUPT=minecraft-przetrwanie STUB_INTERRUPT_SIGNAL=INT

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 130 ]
  [ "$(tail -n 1 "$STUB_LOG")" = "docker compose stop minecraft-przetrwanie" ]
}

@test "passes the wait timeout to compose" {
  export WAIT_TIMEOUT_SECONDS=42 STUB_CHANGED=pvp

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 0 ]
  assert_called "compose up -d --no-deps --wait --wait-timeout 42 pvp"
  assert_called "compose up -d --no-deps --wait --wait-timeout 42 docker-api packs lazymc"
}

@test "keeps going when one server does not become healthy, then exits 2" {
  export STUB_CHANGED="minecraft-przetrwanie pvp" STUB_UP_FAIL=minecraft-przetrwanie

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 2 ]
  assert_called "compose stop minecraft-przetrwanie"
  assert_called "compose up -d --no-deps --wait --wait-timeout 1800 pvp"
  assert_output_contains "did not become healthy: minecraft-przetrwanie"
}

@test "exits 2 when servers cannot be stopped" {
  export STUB_CHANGED="minecraft-przetrwanie pvp" STUB_SERVERS_STOP_EXIT=1

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 2 ]
  assert_output_contains "could not stop: minecraft-przetrwanie pvp"
  assert_output_contains "docker compose restart lazymc"
}

@test "still starts the proxy when containers cannot be created, then exits 2" {
  export STUB_CREATE_EXIT=1

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 2 ]
  assert_called "compose up -d --no-deps --wait --wait-timeout 1800 docker-api packs lazymc"
  assert_output_contains "could not create every server"
}

@test "reports servers that never started, which the proxy cannot wake" {
  export STUB_CHANGED=pvp STUB_STUCK=pvp STUB_UP_FAIL=pvp

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 2 ]
  assert_output_contains "never started: pvp"
}

@test "fails with exit 1 when the proxy or a support service does not become healthy" {
  export STUB_PROXY_UP_EXIT=1

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 1 ]
  assert_output_contains "the proxy or its support services did not become healthy"
}

@test "fails before touching anything when compose.yaml does not render" {
  export STUB_CONFIG_EXIT=1

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 1 ]
  assert_output_contains "docker compose config failed"
  refute_called "compose create"
  refute_called "compose stop"
}

@test "fails when compose.yaml has no servers" {
  export STUB_SERVICES="docker-api packs lazymc"

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 1 ]
  assert_output_contains "no servers"
  refute_called "compose create"
  refute_called "compose stop"
}

@test "rejects unknown arguments" {
  run "$REPO_ROOT/scripts/up.sh" --bogus

  [ "$status" -eq 1 ]
  assert_output_contains "usage:"
  refute_called "compose create"
  refute_called "compose stop"
}
