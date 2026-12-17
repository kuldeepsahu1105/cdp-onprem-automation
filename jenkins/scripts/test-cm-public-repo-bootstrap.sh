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
    "Download official Cloudera Manager yum repo file (RHEL, public)"
]
download = public_task["ansible.builtin.get_url"]
assert "cm_repo_public_base_url" in download["url"]
assert "cm_repo_version_path | default(cm_version)" in download["url"]
assert download["dest"] == "{{ os.cm_repo_dir }}/{{ os.cm_repo_file }}"
assert download["url_username"] == "{{ cm_repo_username }}"
assert download["url_password"] == "{{ cm_repo_password }}"
assert download["force_basic_auth"] is True
assert download["timeout"] == 30
assert public_task["when"] == [
    'ansible_os_family == "RedHat"',
    "cm_repo_source == 'public'",
]

assert "Download Cloudera Manager yum repo over IPv4" not in tasks_text
assert "no_log:" not in tasks_text
assert ".ipv4-download" not in tasks_text
assert "community.general.ini_file" not in tasks_text

renderer = (
    root / "jenkins/scripts/render-ansible-group-vars-override.py"
).read_text()
assert "def _normalize_cm_release_overrides" in renderer
assert 'overrides["cm_repo_version_path"] = normalized_version' in renderer

group_vars = (root / "ansible-playbooks/group_vars/all.yml").read_text()
mirror_facts = (
    root / "ansible-playbooks/roles/cm_install/tasks/set_cm_mirror_facts.yml"
).read_text()
mirror_rhel = (
    root / "ansible-playbooks/roles/cm_install/tasks/mirror_internal_cm_rhel.yml"
).read_text()
mirror_apt = (
    root / "ansible-playbooks/roles/cm_install/tasks/mirror_internal_cm_apt.yml"
).read_text()
assert 'cdh_version: "7.3.4.1"' in group_vars
assert "if cdh_version == '7.3.4'" in group_vars
assert 'cdh_repo_version_path: "{{ cdh_version_normalized }}"' in group_vars
assert "cdh_repo_version_path }}/parcels/" in group_vars
assert "cdh_repo_version_path }}/parcels/manifest.json" in mirror_facts
assert "cdh_repo_version_path }}/parcels/{{ cdh_parcel_filename }}" in mirror_rhel
assert "cdh_repo_version_path }}/parcels/{{ cdh_parcel_filename }}" in mirror_apt

print("CM public repository bootstrap checks passed")
PY
