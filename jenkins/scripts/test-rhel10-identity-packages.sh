#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tasks="${repo_root}/ansible-playbooks/roles/identity/tasks/install_identity_client_packages.yml"

python3 - "$tasks" <<'PY'
from pathlib import Path
import sys
import yaml

tasks = yaml.safe_load(Path(sys.argv[1]).read_text())
by_name = {task.get("name"): task for task in tasks}

sync = by_name[
    "Synchronize RHEL 10 Kerberos libraries with enabled repositories"
]
command = sync["ansible.builtin.command"]["cmd"]
assert "distro-sync krb5-libs" in command
assert "dnf -y" in command
assert "--disablerepo={{ repo }}" in command

conditions = sync["when"]
assert 'ansible_os_family == "RedHat"' in conditions
assert "ansible_distribution_major_version | int >= 10" in conditions
assert "identity_provider_effective == 'freeipa'" in conditions

install = by_name["Install FreeIPA client packages (RHEL family)"]
assert install["ansible.builtin.dnf"]["name"] == (
    "{{ os_vars[ansible_os_family].freeipa_client_packages }}"
)

print("OK: RHEL 10 Kerberos synchronization is narrowly scoped")
PY
