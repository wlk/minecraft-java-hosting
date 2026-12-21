#!/usr/bin/env bash
# Checks for compose.yaml beyond schema validation:
#   - the file renders (`docker compose config`)
#   - no two services publish the same host port
#   - no two services mount the same data directory read-write
#   - lazymc: no two services share a static IP or a proxy port; each
#     server's lazymc.server.address is its own static IP; the lazymc service
#     publishes every server's proxy port on the same host port and mounts
#     its lazymc.server.directory
set -euo pipefail

cd "$(dirname "$0")/.."

docker compose config --quiet
config_json="$(docker compose config --format json)"

failed=0

report_duplicates() {
  local label="$1" values="$2" dupes
  dupes="$(sort <<<"$values" | uniq -d)"
  if [[ -n "$dupes" ]]; then
    echo "error: duplicate ${label}:" >&2
    echo "$dupes" >&2
    failed=1
  fi
}

ports="$(jq -r '.services[].ports[]?.published' <<<"$config_json")"
# The lazymc proxy mounts every server's data directory read-only.
data_dirs="$(jq -r '.services[].volumes[]? | select(.type == "bind" and (.read_only | not)) | .source' \
  <<<"$config_json")"
static_ips="$(jq -r '.services[].networks // {} | .[]?.ipv4_address // empty' <<<"$config_json")"
proxy_ports="$(jq -r '.services[].labels["lazymc.port"] // empty' <<<"$config_json")"
# lazymc listens on lazymc.port inside its container; players use the host port.
published_by_proxy="$(jq -r '.services.lazymc.ports[]? | select((.published | tostring) == (.target | tostring))
  | .target' <<<"$config_json")"
# Servers whose lazymc.server.address is not "<own static IP>:25565".
wrong_addresses="$(jq -r '.services | to_entries[] | select(.value.labels["lazymc.enabled"] == "true")
  | select(.value.labels["lazymc.server.address"]
      != ((.value.networks.servers.ipv4_address // "?") + ":25565")) | .key' <<<"$config_json")"
# Servers whose lazymc.server.directory is not mounted on the lazymc service.
unmounted_dirs="$(jq -r '[.services.lazymc.volumes[]?.target] as $mounts | .services | to_entries[]
  | select(.value.labels["lazymc.enabled"] == "true")
  | select(.value.labels["lazymc.server.directory"] as $dir | $mounts | index($dir) | not) | .key' \
  <<<"$config_json")"

report_duplicates "host ports" "$ports"
report_duplicates "data directories" "$data_dirs"
report_duplicates "static IPs" "$static_ips"
report_duplicates "lazymc ports" "$proxy_ports"

report_list() {
  local label="$1" values="$2"
  if [[ -n "$values" ]]; then
    echo "error: ${label}:" >&2
    echo "$values" >&2
    failed=1
  fi
}

report_list "lazymc.port not published by the lazymc service on the same host port" \
  "$(comm -23 <(sort -u <<<"$proxy_ports") <(sort -u <<<"$published_by_proxy"))"
report_list "lazymc.server.address is not the server's own static IP:25565" "$wrong_addresses"
report_list "lazymc.server.directory not mounted on the lazymc service" "$unmounted_dirs"

if [[ "$failed" -ne 0 ]]; then
  exit 1
fi
echo "compose.yaml OK"
