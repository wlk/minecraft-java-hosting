#!/usr/bin/env bash
# Checks for compose.yaml beyond schema validation:
#   - the file renders (`docker compose config`)
#   - no two services publish the same host port
#   - no two services mount the same data directory read-write
#   - lazymc: no two services share a static IP or a proxy port; each
#     server's lazymc.server.address is its own static IP and its lazymc.group
#     is its service name (up.sh relies on it); the lazymc service publishes
#     every server's proxy port on the same host port
set -euo pipefail

cd "$(dirname "$0")/.."

# Set on the host in .env (README: Resource packs); any value renders here.
export PACKS_URL="${PACKS_URL:-http://packs.invalid:8080}"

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
# Read-only binds (the Docker socket, icons, worlds the packs service reads)
# are not data directories.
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
wrong_groups="$(jq -r '.services | to_entries[] | select(.value.labels["lazymc.enabled"] == "true")
  | select(.value.labels["lazymc.group"] != .key) | .key' <<<"$config_json")"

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
report_list "lazymc.group is not the service name" "$wrong_groups"

if [[ "$failed" -ne 0 ]]; then
  exit 1
fi
echo "compose.yaml OK"
