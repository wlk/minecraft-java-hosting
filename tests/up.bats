#!/usr/bin/env bats
# Tests for scripts/up.sh (docker is stubbed).

load helpers

setup() {
  setup_stubs
}

# The compose calls up.sh made, in order, without config/ps queries.
compose_calls() {
  grep -oE 'compose (stop|up) .*' "$STUB_LOG"
}

@test "boots each server alone, then stops it, then starts the proxy" {
  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 0 ]
  run compose_calls
  [ "$output" = "compose stop lazymc
compose up -d --no-deps --wait --wait-timeout 1800 minecraft-przetrwanie
compose stop minecraft-przetrwanie
compose up -d --no-deps --wait --wait-timeout 1800 pvp
compose stop pvp
compose up -d --no-deps --wait --wait-timeout 1800 docker-api packs lazymc" ]
}

@test "passes the wait timeout to compose" {
  export WAIT_TIMEOUT_SECONDS=42

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 0 ]
  assert_called "compose up -d --no-deps --wait --wait-timeout 42 pvp"
  assert_called "compose up -d --no-deps --wait --wait-timeout 42 docker-api packs lazymc"
}

@test "keeps going when one server does not become healthy, then exits 2" {
  export STUB_UP_FAIL=minecraft-przetrwanie

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 2 ]
  assert_called "compose stop minecraft-przetrwanie"
  assert_called "compose up -d --no-deps --wait --wait-timeout 1800 pvp"
  assert_called "compose up -d --no-deps --wait --wait-timeout 1800 docker-api packs lazymc"
  assert_output_contains "did not become healthy: minecraft-przetrwanie"
}

@test "still starts the proxy when servers cannot be stopped, then exits 2" {
  export STUB_SERVERS_STOP_EXIT=1

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 2 ]
  assert_called "compose up -d --no-deps --wait --wait-timeout 1800 docker-api packs lazymc"
  assert_output_contains "could not stop: minecraft-przetrwanie pvp"
}

@test "reports servers that never started, which the proxy cannot wake" {
  export STUB_CREATED="pvp"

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
  refute_called "compose stop"
}

@test "fails when compose.yaml has no servers" {
  export STUB_SERVICES="docker-api packs lazymc"

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 1 ]
  assert_output_contains "no servers"
  refute_called "compose stop"
}

@test "rejects arguments" {
  run "$REPO_ROOT/scripts/up.sh" --bogus

  [ "$status" -eq 1 ]
  assert_output_contains "usage:"
  refute_called "compose stop"
}
