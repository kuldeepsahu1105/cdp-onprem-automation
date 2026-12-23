#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
TASKS="$REPO_ROOT/ansible-playbooks/roles/cm_security/tasks/configure_cm_cms_autotls_trust.yml"
BASE_TASKS="$REPO_ROOT/ansible-playbooks/roles/cdh_base_cluster/tasks/setup_base_cluster.yml"
CMS_TASKS="$REPO_ROOT/ansible-playbooks/roles/cm_security/tasks/configure_cm_cms_api.yml"
POST_AUTOTLS_TASKS="$REPO_ROOT/ansible-playbooks/roles/cm_security/tasks/reconcile_cm_cms_after_autotls.yml"
HEALTH_TASKS="$REPO_ROOT/ansible-playbooks/roles/cdh_base_cluster/tasks/verify_base_cluster_service_health.yml"
CANARY_TASKS="$REPO_ROOT/ansible-playbooks/roles/cdh_base_cluster/tasks/repair_hive_servicemonitor_canary.yml"
SET_API_URL_TASKS="$REPO_ROOT/ansible-playbooks/roles/cm_security/tasks/set_cm_api_url.yml"
SELECT_API_HOST_TASKS="$REPO_ROOT/ansible-playbooks/roles/cm_security/tasks/select_cm_api_probe_host.yml"
WAIT_API_TASKS="$REPO_ROOT/ansible-playbooks/roles/cm_security/tasks/wait_for_cm_api.yml"
AGENT_JAVA_TASKS="$REPO_ROOT/ansible-playbooks/common_tasks/configure_cm_agent_java_home.yml"
HIVE_PARENT_TASKS="$REPO_ROOT/ansible-playbooks/common_tasks/reconcile_cm_servicemonitor_hive_parent_jars.yml"
HIVE_PARENT_SCRIPT="$REPO_ROOT/scripts/lib/reconcile_cm_servicemonitor_hive_parent_jars.sh"
CM_INSTALL_TASKS="$REPO_ROOT/ansible-playbooks/roles/cm_install/tasks/install_cm_server.yml"

python3 - "$TASKS" "$BASE_TASKS" "$CMS_TASKS" "$POST_AUTOTLS_TASKS" "$HEALTH_TASKS" "$CANARY_TASKS" "$SET_API_URL_TASKS" "$SELECT_API_HOST_TASKS" "$WAIT_API_TASKS" "$AGENT_JAVA_TASKS" "$HIVE_PARENT_TASKS" "$CM_INSTALL_TASKS" "$HIVE_PARENT_SCRIPT" <<'PY'
from pathlib import Path
import sys

tasks = Path(sys.argv[1]).read_text()
base_tasks = Path(sys.argv[2]).read_text()
cms_tasks = Path(sys.argv[3]).read_text()
post_autotls_tasks = Path(sys.argv[4]).read_text()
health_tasks = Path(sys.argv[5]).read_text()
canary_tasks = Path(sys.argv[6]).read_text()
set_api_url_tasks = Path(sys.argv[7]).read_text()
select_api_host_tasks = Path(sys.argv[8]).read_text()
wait_api_tasks = Path(sys.argv[9]).read_text()
agent_java_tasks = Path(sys.argv[10]).read_text()
hive_parent_tasks = Path(sys.argv[11]).read_text()
cm_install_tasks = Path(sys.argv[12]).read_text()
hive_parent_script = Path(sys.argv[13]).read_text()

drift_start = tasks.index("- name: CMS — detect drift in MGMT TLS client truststore settings")
drift_end = tasks.index("- name: CMS — detect obsolete service-level client keystore safety valve", drift_start)
drift = tasks[drift_start:drift_end]

assert "ssl_client_truststore_location" in drift
assert "selectattr('name', 'equalto', 'ssl_client_truststore_password')" not in drift
assert "autotls_applied_this_run" in drift
assert "cm_cms_update_autotls_truststore_password" in drift

opts_start = tasks.index("- name: CMS — build Service Monitor Auto-TLS JVM options")
opts_end = tasks.index("- name: CMS — classify redacted Service Monitor Java options", opts_start)
opts = tasks[opts_start:opts_end]
assert "cms_servicemonitor_existing_java_opts_item.get(" in opts
assert "'value'," in opts
assert "cms_servicemonitor_existing_java_opts_item.get('default', '')" in opts

def truststore_needs_update(location_matches, autotls_applied=False, explicit_repair=False):
    return not location_matches or autotls_applied or explicit_repair


def servicemonitor_needs_update(
    checks,
    duplicate_checks=None,
    redacted=False,
    explicit_repair=False,
    lifecycle_forced=False,
):
    duplicate_checks = duplicate_checks or [False] * len(checks)
    return (
        (not redacted and (not all(checks) or any(duplicate_checks)))
        or explicit_repair
        or lifecycle_forced
    )


# Fresh install: paths/options are absent, so both configurations must be written.
assert truststore_needs_update(False)
assert servicemonitor_needs_update([False] * 6)

# Existing unchanged install: non-secret settings match and CM may redact secrets.
assert not truststore_needs_update(True)
assert not servicemonitor_needs_update([False] * 6, redacted=True)
assert not servicemonitor_needs_update([True] * 6)
assert servicemonitor_needs_update([True] * 6, duplicate_checks=[True] * 6)

# Intentional CA/password changes still force reconciliation.
assert truststore_needs_update(True, autotls_applied=True)
assert truststore_needs_update(True, explicit_repair=True)
assert servicemonitor_needs_update([True] * 6, explicit_repair=True)
assert servicemonitor_needs_update(
    [False] * 6, redacted=True, lifecycle_forced=True
)

assert "cm_cms_force_autotls_identity_update" in tasks
assert "cms_service_get.status | default(0) | int == 404" in cms_tasks
assert "autotls_applied_this_run | default(false) | bool" in post_autotls_tasks

memory_drift_start = cms_tasks.index(
    "- name: CMS — detect Service Monitor role config drift"
)
memory_drift_end = cms_tasks.index(
    "- name: CMS — configure Service Monitor role config group",
    memory_drift_start,
)
memory_drift = cms_tasks[memory_drift_start:memory_drift_end]
assert "firehose_heapsize" in memory_drift
assert "cm_cms_servicemonitor_heap_bytes" in memory_drift
assert "firehose_non_java_memory_bytes" in memory_drift
assert "cm_cms_servicemonitor_memory_bytes" in memory_drift

memory_put_start = memory_drift_end
memory_put_end = cms_tasks.index(
    "- name: CMS — read Reports Manager role config group",
    memory_put_start,
)
memory_put = cms_tasks[memory_put_start:memory_put_end]
assert "firehose_heapsize" in memory_put
assert "cm_cms_servicemonitor_heap_bytes" in memory_put
assert "firehose_non_java_memory_bytes" in memory_put
assert "cm_cms_servicemonitor_memory_bytes" in memory_put

trust_start = base_tasks.index(
    "- name: Reconcile CMS Auto-TLS client identity for service monitoring"
)
trust_end = base_tasks.index(
    "- name: Determine whether Cloudera Management Service restart is required",
    trust_start,
)
trust = base_tasks[trust_start:trust_end]
assert "cm_cms_force_autotls_identity_update" in trust
assert "base_cluster_cluster_autotls_applied_this_run" in trust
assert "base_cluster_first_run_required" not in trust
assert "base_cluster_partial_first_run_recovery_required" not in trust

restart_start = base_tasks.index(
    "- name: Determine whether Cloudera Management Service restart is required"
)
restart_end = base_tasks.index(
    "- name: Restart Cloudera Management Service after management configuration changes",
    restart_start,
)
restart_gate = base_tasks[restart_start:restart_end]
assert "base_cluster_first_run_required" not in restart_gate
assert "base_cluster_partial_first_run_recovery_required" not in restart_gate
assert "cms_service_truststore_put" in restart_gate
assert "cm_servicemonitor_hive_parent_jar_repair" in restart_gate

assert "service.get('healthChecks', [])" in health_tasks
assert "check.get('explanation', '')" in health_tasks
assert "failed_checks[:3]" in health_tasks

assert "HIVEMETASTORE_CANARY_HEALTH" in canary_tasks
assert "base_cluster_hive_canary_healthy_before_repair" in canary_tasks
assert "base_cluster_hive_canary_initial_wait_retries" in canary_tasks
assert "base_cluster_hive_canary_repair_wait_retries" in canary_tasks
assert "restart CMS to reload Service Monitor Hive client configuration" not in canary_tasks
assert base_tasks.index(
    "- name: Verify and repair Hive Metastore Service Monitor canary"
) < base_tasks.index(
    "- name: Require healthy enabled base cluster services"
)
assert canary_tasks.index(
    "wait for Hive Metastore canary health"
) < canary_tasks.index(
    "inspect the active Service Monitor log for Hive classloader failure"
)
assert "NoClassDefFoundError: Could not initialize class" in canary_tasks
assert "cloudera-manager-daemons" in canary_tasks
assert "HiveMetaStoreClient.class" in canary_tasks
assert "NoClassDefFoundError: org/apache/hadoop/conf/Configuration" in canary_tasks
assert 'test -d "${candidate}" || continue' in canary_tasks
assert "failed_when: false" in canary_tasks[
    canary_tasks.index(
        "- name: Hive canary — inspect installed versions and Hive class providers"
    ):canary_tasks.index(
        "- name: Hive canary — resolve installed CM and Runtime versions"
    )
]
assert "reconcile_cm_servicemonitor_hive_parent_jars.sh" in hive_parent_tasks
assert "cloudera-manager-daemons" in hive_parent_script
assert "providers_equivalent" in hive_parent_script
assert "base_cluster_hive_canary_parent_jar_disabled_suffix" in canary_tasks
assert "reconcile_cm_servicemonitor_hive_parent_jars.yml" in canary_tasks
assert "*.jar.disabled-*parent" in hive_parent_script
assert "existing_disabled_provider=" in hive_parent_script
assert "removed_restored_provider=" in hive_parent_script
assert "/opt/cloudera/parcels/CDH/jars" in hive_parent_script
assert "runtime_provider=" in hive_parent_script
assert "cdh7-hive-client-*-shaded.jar" in hive_parent_script
assert "runtime_hive_client_bridge=" in hive_parent_script
assert "repair_changed=true" in hive_parent_script
assert "reconcile_cm_servicemonitor_hive_parent_jars.yml" in cm_install_tasks
assert cm_install_tasks.index("reconcile_cm_servicemonitor_hive_parent_jars.yml") < cm_install_tasks.index(
    "Start and enable Cloudera Manager Server"
)
assert base_tasks.index(
    "- name: Reconcile Service Monitor Hive parent classpath before CMS health checks"
) < base_tasks.index(
    "- name: Determine whether Cloudera Management Service restart is required"
)
assert "reinstall" not in canary_tasks
assert "restart_cm_management_service_api.yml" in canary_tasks
assert "disable the canary" in canary_tasks
assert "[200, 301, 303, 401, 403]" not in set_api_url_tasks
assert "[301, 303]" not in set_api_url_tasks
assert "[200, 301, 303, 401, 403]" not in select_api_host_tasks
assert "[200, 301, 303, 401, 403]" not in wait_api_tasks
assert "[200, 301, 302, 303, 401, 403]" in set_api_url_tasks
assert "[301, 302, 303]" in set_api_url_tasks

assert "/etc/default/cloudera-scm-agent" in agent_java_tasks
assert "export JAVA_HOME=" in agent_java_tasks
assert "java_version" in agent_java_tasks
assert base_tasks.index(
    "- name: Pin configured Java runtime for Service Monitor"
) < base_tasks.index(
    "- name: Reconcile CMS Auto-TLS client identity for service monitoring"
)

print("OK: CMS Auto-TLS supports fresh installs and idempotent reruns")
PY

"$REPO_ROOT/jenkins/scripts/test-cm-hive-parent-reconciliation.sh"
