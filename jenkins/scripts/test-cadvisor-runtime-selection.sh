#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
resolver="$repo_root/scripts/lib/resolve_cadvisor_runtime.sh"
cadvisor_tasks="$repo_root/ansible-playbooks/roles/monitoring/tasks/install_cadvisor_host.yml"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

write_runtime() {
  local path="$1" running="$2" exists="$3"
  cat >"$path" <<EOF
#!/usr/bin/env bash
case "\${1:-}" in
  info)
    exit 0
    ;;
  inspect)
    if [[ "$exists" != true ]]; then
      exit 1
    fi
    printf '[{"State":{"Running":%s}}]\n' "$running"
    ;;
  *)
    exit 1
    ;;
esac
EOF
  chmod +x "$path"
}

write_runtime "$tmp_dir/docker" false true
write_runtime "$tmp_dir/podman" true true

selected="$(
  PATH="$tmp_dir:/usr/bin:/bin" \
    bash "$resolver" cldr-host-cadvisor
)"
[[ "$selected" == "podman|$tmp_dir/podman" ]]

write_runtime "$tmp_dir/docker" false false
write_runtime "$tmp_dir/podman" false false

selected="$(
  PATH="$tmp_dir:/usr/bin:/bin" \
    bash "$resolver" cldr-host-cadvisor
)"
[[ "$selected" == "docker|$tmp_dir/docker" ]]

grep -Fq -- "- init" "$cadvisor_tasks"
grep -Fq "Start stopped Podman cAdvisor when initialization cannot recover it" "$cadvisor_tasks"
grep -Fq -- "- reload" "$cadvisor_tasks"
grep -Fq "_cadvisor_container_inspect_after_remove.rc != 0" "$cadvisor_tasks"
grep -Fq "Require stale host cAdvisor container removal" "$cadvisor_tasks"
grep -Fq "podman system reset" "$repo_root/ansible-playbooks/docs/OPERATIONS_GUIDE.md"

echo "OK: running cAdvisor runtime is preferred before default runtime order"
