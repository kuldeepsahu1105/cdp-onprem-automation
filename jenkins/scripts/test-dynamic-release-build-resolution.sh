#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - \
  "${repo_root}/ansible-playbooks/config.yml" \
  "${repo_root}/ansible-playbooks/group_vars/all.yml" \
  "${repo_root}/ansible-playbooks/roles/cm_install/tasks/mirror_internal_cm_rhel.yml" \
  "${repo_root}/ansible-playbooks/roles/cdh_base_cluster/tasks/setup_base_cluster.yml" \
  "${repo_root}/ansible-playbooks/roles/cm_install/tasks/set_cm_mirror_facts.yml" \
  "${repo_root}/ansible-playbooks/templates/scm_csds_urls.j2" \
  "${repo_root}/ansible-playbooks/common_tasks/normalize_postgresql_pgdg_repository.yml" \
  "${repo_root}/ansible-playbooks/roles/cm_install/tasks/ensure_cm_postgres_databases.yml" <<'PY'
import json
from jinja2 import Environment
from pathlib import Path
import subprocess
import sys

import yaml

(
    config_path,
    group_vars_path,
    mirror_path,
    base_cluster_path,
    mirror_facts_path,
    csd_template_path,
    pgdg_normalize_path,
    postgres_databases_path,
) = map(Path, sys.argv[1:])
expected = {
    "java_version": "21",
    "postgresql_version": 18,
    "cm_version": "7.13.5.0",
    "cdh_version": "7.3.5",
    "ecs_pvc_ds_version": "1.5.5-h40000",
}
for path in (config_path, group_vars_path):
    values = yaml.safe_load(path.read_text())
    assert {key: values[key] for key in expected} == expected

repo_version_path = yaml.safe_load(group_vars_path.read_text())[
    "cm_repo_version_path"
]
template = Environment().from_string(repo_version_path)
assert template.render(cm_version="7.13.4").strip() == "7.13.4.0"
assert template.render(cm_version="7.13.4.0").strip() == "7.13.4.0"
assert template.render(cm_version="7.13.2.6").strip() == "patch/7.13.2.6"
assert template.render(cm_version="7.13.2.20000").strip() == "7.13.2.20000"

mirror_tasks = yaml.safe_load(mirror_path.read_text())
tasks_by_name = {task.get("name"): task for task in mirror_tasks}
resolver = tasks_by_name[
    "Resolve Cloudera Manager RPM filenames from repository listing"
]
argv = resolver["ansible.builtin.command"]["argv"]
script = argv[argv.index("-c") + 1]
packages = [
    "cloudera-manager-agent",
    "cloudera-manager-daemons",
    "cloudera-manager-server",
    "cloudera-manager-server-db-2",
]
listing = "\n".join(
    f'<a href="{package}-7.13.5.0-98765432.el10.x86_64.rpm">'
    for package in packages
)
result = subprocess.run(
    [
        sys.executable,
        "-c",
        script,
        "7.13.5.0",
        "10",
        "x86_64",
        *packages,
    ],
    input=listing,
    text=True,
    capture_output=True,
    check=False,
)
assert result.returncode == 0, result.stderr
assert json.loads(result.stdout) == [
    f"{package}-7.13.5.0-98765432.el10.x86_64.rpm"
    for package in packages
]

csd_rendered = Environment().from_string(csd_template_path.read_text()).render(
    ansible_distribution_major_version="10",
    base_cluster_install_services={},
    cdv_version="8.0.7",
    cdv_dataviz_csd_jar="DATAVIZ.jar",
    cfm_version="2.1.7.3004",
    cfm_nifi_registry_csd_jar="NIFIREGISTRY.jar",
    cfm_nifi_csd_jar="NIFI.jar",
)
assert "/cdv/8.0.7/redhat8/yum/DATAVIZ.jar" in csd_rendered
assert "/cfm2/2.1.7.3004/redhat9/yum/tars/parcel/NIFI.jar" in csd_rendered
assert "/redhat10/" not in csd_rendered

pgdg_normalize = pgdg_normalize_path.read_text()
postgres_databases = postgres_databases_path.read_text()
assert "['8', '9', '10']" in pgdg_normalize
assert postgres_databases.count("['8', '9', '10']") >= 4

base_cluster_tasks = yaml.safe_load(base_cluster_path.read_text())
selection = next(
    task for task in base_cluster_tasks
    if task.get("name")
    == "Select published CDH parcel versions for configured release"
)
selection_expression = selection["ansible.builtin.set_fact"][
    "base_cluster_cdh_parcel_versions_available"
]
assert "cdh_release_patch" in selection_expression

mirror_fact_tasks = yaml.safe_load(mirror_facts_path.read_text())
mirror_facts_by_name = {
    task.get("name"): task for task in mirror_fact_tasks
}
assert "Read configured CDH parcel manifest for internal mirror" in mirror_facts_by_name
mirror_selection = mirror_facts_by_name[
    "Select published CDH parcel file for internal mirror target"
]["ansible.builtin.set_fact"]["cdh_mirror_parcel_filenames_available"]
assert "cdh_release_patch" in mirror_selection
assert "cdh_parcel_os_suffix_effective" in mirror_selection

print("Dynamic CM and CDH build resolution checks passed")
PY
