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

kernel_modules = by_name[
    "Install RHEL 10 kernel modules required by Docker bridge networking"
]
assert kernel_modules["ansible.builtin.dnf"]["name"] == (
    "kernel-modules-extra-{{ ansible_kernel }}"
)
assert "ansible_distribution_major_version | int >= 10" in kernel_modules["when"]

modprobe = by_name["Load RHEL 10 addrtype netfilter module for Docker"]
assert modprobe["ansible.builtin.command"]["argv"] == ["modprobe", "xt_addrtype"]
assert "ansible_distribution_major_version | int >= 10" in modprobe["when"]

module_assertion = by_name[
    "Fail when RHEL 10 Docker netfilter module is unavailable"
]
assert "portal_xt_addrtype_module.stat.exists | default(false)" in (
    module_assertion["ansible.builtin.assert"]["that"]
)
assert "ansible_distribution_major_version | int >= 10" in module_assertion["when"]

install = by_name[
    "Install Docker CE engine and Compose plugin (RHEL family)"
]["ansible.builtin.dnf"]["name"]
assert install == [
    "docker-ce",
    "docker-ce-cli",
    "containerd.io",
    "docker-compose-plugin",
]

startup = by_name["Enable and start Docker"]
rescue_text = str(startup["rescue"])
assert "systemctl" in rescue_text
assert "journalctl" in rescue_text
assert "--no-pager" in rescue_text

print("OK: RHEL 10 Docker transition is scoped and diagnostic")
PY
