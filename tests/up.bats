#!/usr/bin/env bats
# Tests for scripts/up.sh (docker is stubbed).

load helpers

setup() {
  setup_stubs
}

@test "stops the proxy, starts and stops the servers, then starts the proxy" {
  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 0 ]
  run grep -oE 'compose (stop|up)( -d)?( --no-deps)?( --wait)?' "$STUB_LOG"
  [ "$output" = $'compose stop\ncompose up -d --wait\ncompose stop\ncompose up -d --no-deps --wait' ]
}

@test "starts every server, but not the proxy or its Docker API filter, in the server step" {
  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 0 ]
  assert_called "compose stop lazymc"
  assert_called "compose up -d --wait --wait-timeout 1800 minecraft-przetrwanie pvp"
  assert_called "compose stop minecraft-przetrwanie pvp"
  assert_called "compose up -d --no-deps --wait --wait-timeout 1800 docker-api lazymc"
  refute_called "minecraft-przetrwanie pvp docker-api"
}

@test "passes the wait timeout to compose" {
  export WAIT_TIMEOUT_SECONDS=42

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 0 ]
  assert_called "compose up -d --wait --wait-timeout 42 minecraft-przetrwanie pvp"
  assert_called "--no-deps --wait --wait-timeout 42 docker-api lazymc"
}

@test "still starts the proxy when servers do not become healthy, then exits 2" {
  export STUB_UP_EXIT=1

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 2 ]
  assert_called "compose up -d --no-deps --wait --wait-timeout 1800 docker-api lazymc"
  assert_output_contains "did not all become healthy"
}

@test "still starts the proxy when servers cannot be stopped, then exits 2" {
  export STUB_SERVERS_STOP_EXIT=1

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 2 ]
  assert_called "compose up -d --no-deps --wait --wait-timeout 1800 docker-api lazymc"
  assert_output_contains "could not stop all servers"
}

@test "reports servers that never started, which the proxy cannot wake" {
  export STUB_UP_EXIT=1 STUB_CREATED="pvp"

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 2 ]
  assert_output_contains "never started: pvp"
}

@test "fails with exit 1 when the proxy does not become healthy" {
  export STUB_PROXY_UP_EXIT=1

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 1 ]
  assert_output_contains "proxy did not become healthy"
}

@test "fails before touching anything when compose.yaml does not render" {
  export STUB_CONFIG_EXIT=1

  run "$REPO_ROOT/scripts/up.sh"

  [ "$status" -eq 1 ]
  assert_output_contains "docker compose config failed"
  refute_called "compose stop"
}

@test "fails when compose.yaml has no servers" {
  export STUB_SERVICES="docker-api lazymc"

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
