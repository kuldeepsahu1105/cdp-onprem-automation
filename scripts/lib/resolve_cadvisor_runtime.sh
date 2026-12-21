#!/usr/bin/env bash
set -euo pipefail

container_name="${1:?cAdvisor container name is required}"

candidates=""

add_candidate() {
  local runtime="$1" binary="$2" candidate existing
  [[ -n "$binary" && -x "$binary" ]] || return 0
  while IFS= read -r existing; do
    [[ -n "$existing" ]] || continue
    [[ "${existing#*|}" != "$binary" ]] || return 0
  done <<<"$candidates"
  "$binary" info >/dev/null 2>&1 || return 0
  candidate="${runtime}|${binary}"
  candidates="${candidates}${candidates:+$'\n'}${candidate}"
}

docker_path="$(command -v docker 2>/dev/null || true)"
add_candidate docker "$docker_path"
add_candidate docker /opt/cloudera/parcels/ECS/docker/docker
add_candidate docker /usr/bin/docker

podman_path="$(command -v podman 2>/dev/null || true)"
add_candidate podman "$podman_path"

container_is_running() {
  local binary="$1" inspect_output
  inspect_output="$("$binary" inspect "$container_name" 2>/dev/null)" ||
    return 1
  printf '%s\n' "$inspect_output" |
    python3 -c \
      'import json,sys; data=json.load(sys.stdin); print(str(bool(data and data[0].get("State", {}).get("Running"))).lower())' |
    grep -qx true
}

container_exists() {
  local binary="$1"
  "$binary" inspect "$container_name" >/dev/null 2>&1
}

while IFS= read -r candidate; do
  [[ -n "$candidate" ]] || continue
  IFS='|' read -r runtime binary <<<"$candidate"
  if container_is_running "$binary"; then
    printf '%s|%s\n' "$runtime" "$binary"
    exit 0
  fi
done <<<"$candidates"

while IFS= read -r candidate; do
  [[ -n "$candidate" ]] || continue
  IFS='|' read -r runtime binary <<<"$candidate"
  if container_exists "$binary"; then
    printf '%s|%s\n' "$runtime" "$binary"
    exit 0
  fi
done <<<"$candidates"

if [[ -n "$candidates" ]]; then
  printf '%s\n' "${candidates%%$'\n'*}"
fi
