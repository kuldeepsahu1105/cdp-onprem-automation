#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
TASKS="$REPO_ROOT/ansible-playbooks/roles/cdh_base_cluster/tasks/setup_base_cluster.yml"
SPEC="$REPO_ROOT/ansible-playbooks/roles/cdh_base_cluster/templates/base_cluster_cluster_spec.j2"
GROUP_VARS="$REPO_ROOT/ansible-playbooks/group_vars/all.yml"
CANARY="$REPO_ROOT/ansible-playbooks/roles/cdh_base_cluster/tasks/repair_hive_servicemonitor_canary.yml"
HDFS_DIRECTORY="$REPO_ROOT/ansible-playbooks/roles/cdh_base_cluster/tasks/reconcile_hdfs_directory.yml"

python3 - "$TASKS" "$SPEC" "$GROUP_VARS" "$CANARY" "$HDFS_DIRECTORY" <<'PY'
from pathlib import Path
import sys
import yaml

tasks = Path(sys.argv[1]).read_text()
spec = Path(sys.argv[2]).read_text()
group_vars = yaml.safe_load(Path(sys.argv[3]).read_text())
canary = Path(sys.argv[4]).read_text()
hdfs_directory = Path(sys.argv[5]).read_text()

assert tasks.count("cdh_version_normalized is version('7.3.3.0', '>=')") == 2
assert group_vars["cdh_version"] == "7.3.5"
assert "version('7.3.4" not in tasks
assert "version('7.3.4" not in spec
assert "{ service: iceberg, dependency: hdfs }" in tasks
assert "{ service: iceberg, dependency: hive }" in tasks
assert "{ service: iceberg, dependency: yarn }" in tasks
assert "{ service: iceberg, dependency: metering_v2 }" in tasks
assert "{ service: iceberg, dependency: impala }" not in tasks
assert "{ service: iceberg, dependency: spark3 }" not in tasks

assert "type: ICEBERG_REPLICATION" in spec
assert "type: ICEBERG_REPLICATION_ADMINSERVER" in spec
assert "type: METERINGV2" in spec
assert "type: METERINGV2_SERVER" in spec
assert "hdfs_service:" in spec
assert "hms_service:" in spec
assert "yarn_service:" in spec
assert spec.count("base_cluster_iceberg_replication_supported") == 3
assert spec.count("base_cluster_metering_v2_supported") == 2
assert "hive_metastore_config_safety_valve:" in spec
assert "<name>hive.metastore.catalog.servlet.path</name>" in spec
assert "<value>icecli</value>" in spec

assert "base_cluster_unsupported_missing_service_types" in tasks
assert "difference(['ICEBERG_REPLICATION', 'METERINGV2'])" in tasks
assert "Add missing Iceberg Replication service to existing cluster" in tasks
assert "cloudera.cluster.service:" in tasks
assert "Add missing Iceberg Replication Admin Server" in tasks
assert "type: ICEBERG_REPLICATION_ADMINSERVER" in tasks
assert "'ICEBERG_REPLICATION' in base_cluster_missing_service_types" in tasks
assert "Add missing Metering V2 service to existing cluster" in tasks
assert "Add missing Metering V2 server" in tasks
assert "type: METERINGV2_SERVER" in tasks
assert "'METERINGV2' in base_cluster_missing_service_types" in tasks
assert "base_cluster_required_config_changed | bool" in tasks
assert "base_cluster_install_services.metering_v2 | default(true) | bool" in tasks
assert "Configure Hive Iceberg catalog compatibility" in tasks
assert "hive_metastore_config_safety_valve" in tasks
assert "base_cluster_hive_metastore_safety_valve_current" in tasks
assert "regex_replace(" in tasks
assert "import_tasks: repair_hive_servicemonitor_canary.yml" in tasks
assert "Service Monitor HiveConf classloader failure" in canary
assert "base_cluster_hive_canary_repair_marker_path" in canary
assert "for proc_dir in /proc/[0-9]*" in hdfs_directory
assert 'tr \'\\0\' \'\\n\' < "/proc/${hdfs_process_pid}/environ"' in hdfs_directory
assert "HADOOP_CREDSTORE_PASSWORD=" in hdfs_directory
assert "credential_provider_configured" in hdfs_directory
assert "process password could not be resolved" in hdfs_directory

print("OK: Runtime 7.3.3+ retains forward-compatible Iceberg and Hive repairs")
PY
