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
    "docker-compose-plugin",
]

for task_name in [
    "Read installed Docker version for RHEL 10 nftables support",
    "Verify Docker supports the nftables firewall backend on RHEL 10",
    "Enable IPv4 forwarding for RHEL 10 Docker bridge networking",
    "Ensure Docker configuration directory exists on RHEL 10",
    "Check existing Docker daemon configuration on RHEL 10",
    "Read existing Docker daemon configuration on RHEL 10",
    "Set default Docker daemon configuration for RHEL 10",
    "Parse existing Docker daemon configuration on RHEL 10",
    "Configure Docker nftables firewall backend on RHEL 10",
]:
    assert "ansible_distribution_major_version | int >= 10" in by_name[task_name]["when"]

version_assertion = by_name[
    "Verify Docker supports the nftables firewall backend on RHEL 10"
]
version_text = str(version_assertion["ansible.builtin.assert"]["that"])
assert "regex_search('[0-9]+')" in version_text

nftables = by_name["Configure Docker nftables firewall backend on RHEL 10"]
nftables_text = str(nftables["ansible.builtin.copy"]["content"])
assert "combine({'firewall-backend': 'nftables'})" in nftables_text
assert "portal_docker_daemon_config" in nftables_text

forwarding = by_name[
    "Enable IPv4 forwarding for RHEL 10 Docker bridge networking"
]["ansible.posix.sysctl"]
assert forwarding["name"] == "net.ipv4.ip_forward"
assert forwarding["value"] == "1"

startup = by_name["Enable and start Docker"]
rescue_text = str(startup["rescue"])
assert "systemctl" in rescue_text
assert "journalctl" in rescue_text
assert "--no-pager" in rescue_text

print("OK: RHEL 10 Docker transition is scoped and diagnostic")
PY
