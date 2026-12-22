#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tasks="${repo_root}/ansible-playbooks/roles/deployment_portal/tasks/install_portal_container_runtime.yml"

python3 - "$tasks" <<'PY'
from pathlib import Path
import sys
import yaml

tasks = yaml.safe_load(Path(sys.argv[1]).read_text())
by_name = {task.get("name"): task for task in tasks}

cleanup = by_name[
    "Remove RHEL 10 container runtime packages that conflict with Docker CE"
]
assert cleanup["ansible.builtin.dnf"]["name"] == ["podman", "runc"]
conditions = cleanup["when"]
assert "ansible_distribution_major_version | int >= 10" in conditions
assert "ansible_os_family == 'RedHat'" in conditions

install = by_name[
    "Install Docker CE engine and Compose plugin (RHEL family)"
]["ansible.builtin.dnf"]["name"]
assert install == [
    "docker-ce",
    "docker-ce-cli",
    "containerd.io",
    "docker-buildx-plugin",
    "docker-compose-plugin",
]

startup = by_name["Enable and start Docker"]
rescue_text = str(startup["rescue"])
assert "systemctl" in rescue_text
assert "journalctl" in rescue_text
assert "--no-pager" in rescue_text

print("OK: RHEL 10 Docker transition is scoped and diagnostic")
PY
