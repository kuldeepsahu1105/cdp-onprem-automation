#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "$repo_root" <<'PY'
from pathlib import Path
import sys
import yaml

root = Path(sys.argv[1])
tasks_path = (
    root / "ansible-playbooks/roles/cm_install/tasks/configure_cm_repo.yml"
)
tasks_text = tasks_path.read_text()
tasks = yaml.safe_load(tasks_text)
tasks_by_name = {task.get("name"): task for task in tasks}

public_task = tasks_by_name[
    "Configure Cloudera Manager yum repository from template (RHEL, public)"
]
template = public_task["ansible.builtin.template"]
assert template["src"] == "templates/cloudera-manager.repo.j2"
assert template["dest"] == "{{ os.cm_repo_dir }}/{{ os.cm_repo_file }}"
assert public_task["when"] == [
    'ansible_os_family == "RedHat"',
    "cm_repo_source == 'public'",
]

ipv4_task = tasks_by_name[
    "Force IPv4 for Cloudera Manager yum repository access"
]
assert ipv4_task["community.general.ini_file"]["option"] == "ip_resolve"
assert ipv4_task["community.general.ini_file"]["value"] == "4"

assert "Download Cloudera Manager yum repo over IPv4" not in tasks_text
assert "no_log:" not in tasks_text
assert ".ipv4-download" not in tasks_text

repo_template = (
    root
    / "ansible-playbooks/roles/cm_install/templates/templates/cloudera-manager.repo.j2"
).read_text()
for required in (
    "baseurl={{ cm_repo_public_base_url }}/cm7/",
    "gpgkey={{ cm_repo_public_base_url }}/cm7/",
    "username={{ cm_repo_username }}",
    "password={{ cm_repo_password }}",
):
    assert required in repo_template

print("CM public repository bootstrap checks passed")
PY
