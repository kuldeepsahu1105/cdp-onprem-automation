#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "$repo_root" <<'PY'
from pathlib import Path
import sys
import yaml

root = Path(sys.argv[1])
role_tasks = root / "ansible-playbooks/roles/ecs/tasks"
group_vars = yaml.safe_load(
    (root / "ansible-playbooks/group_vars/all.yml").read_text()
)
assert group_vars["ecs_coredns_extended_verification_enabled"] is False
setup_text = (role_tasks / "setup_cluster.yml").read_text()
setup = yaml.safe_load(setup_text)
setup_by_name = {task.get("name"): task for task in setup}
phased = (
    role_tasks / "ecs_phased_cluster_install.yml"
).read_text()
phased_tasks = yaml.safe_load(phased)
phased_by_name = {task.get("name"): task for task in phased_tasks}
playbook = (
    root / "ansible-playbooks/33_setup_ecs_cluster.yml"
).read_text()
assert "Restore managed DNS resolver configuration on ECS hosts" in playbook
assert playbook.index("common_tasks/configure_resolv_conf.yml") < playbook.index(
    "tasks_from: setup_cluster"
)
assert "ecs_reconcile_coredns.yml" in phased
assert "ecs_coredns_first_run_bootstrap: true" in phased
health_wait = phased_by_name[
    "Wait for ECS hosts to leave BAD health before cluster creation"
]
assert health_wait["ansible.builtin.uri"]["url"].endswith("/hosts?view=full")
assert health_wait["delegate_to"] == "{{ cm_cluster_module_delegate_to }}"
assert "healthSummary" in str(health_wait["until"])
assert phased.index(
    "Require healthy ECS hosts before parcel distribution"
) < phased.index("Create ECS experience cluster shell")
assert group_vars["ecs_cm_host_health_wait_retries"] == 24
assert group_vars["ecs_cm_host_health_wait_delay"] == 15
bootstrap_text = (
    role_tasks / "ecs_stage_coredns_bootstrap.yml"
).read_text()
assert "ecs_coredns_bootstrap_helm_values" in bootstrap_text
assert "ecs_coredns_bootstrap_helm_config" in bootstrap_text
assert "to_nice_yaml(indent=2, sort_keys=false)" in bootstrap_text
assert "{% for reverse_zone" not in bootstrap_text
dns_preflight = setup_by_name[
    "Resolve ECS console DNS from every ECS node before First Run"
]
assert dns_preflight["loop"] == "{{ ecs_dns_preflight_hosts }}"
assert dns_preflight["delegate_to"] == "{{ item }}"
assert dns_preflight["connection"] == "ssh"
dns_gate = setup_by_name[
    "Require every ECS node to resolve the console to the master private IP"
]
assert dns_gate["loop"] == "{{ ecs_console_dns_from_nodes.results }}"
assert "create-environment CLI" in dns_gate["ansible.builtin.assert"]["fail_msg"]
assert setup_text.index(
    "Resolve ECS console DNS from every ECS node before First Run"
) < setup_text.index(
    "Phased ECS cluster install (reference-aligned)"
)
assert phased.index("ecs_install_control_plane.yml") < phased.index(
    "ecs_reconcile_coredns.yml"
) < phased.index(
    "ecs_configure_cli_tools.yml"
) < phased.index(
    "ecs_wait_control_plane_first_run.yml"
) < phased.index(
    "Start ECS cluster services and roles"
)

coredns_tasks = yaml.safe_load(
    (role_tasks / "ecs_reconcile_coredns.yml").read_text()
)
coredns_text = (role_tasks / "ecs_reconcile_coredns.yml").read_text()
coredns_by_name = {task.get("name"): task for task in coredns_tasks}
assert "Build verified ECS node-local identity-domain forwarding policy" in (
    coredns_by_name
)
assert "ecs_resolve_coredns_resources.yml" in coredns_text
read_corefile = coredns_by_name["Read ECS CoreDNS Corefile"]
assert "until" not in read_corefile
assert "retries" not in read_corefile

active_read = setup_by_name["Read active ECS cluster commands"]
assert active_read["ansible.builtin.uri"]["url"].endswith(
    "/commands?view=full"
)
assert active_read["delegate_to"] == "{{ cm_cluster_module_delegate_to }}"

control_planes_read = setup_by_name[
    "Read existing ECS control plane records for reporting"
]
assert control_planes_read["ansible.builtin.uri"]["url"].endswith(
    "/controlPlanes?view=full"
)
assert control_planes_read["when"] == "existing_ecs_cluster.status == 200"
cluster_report = setup_by_name["Report existing ECS cluster details"]
assert "Existing ECS cluster found; installation will adopt it." in str(
    cluster_report["ansible.builtin.debug"]["msg"]
)
assert "existing_ecs_active_commands.json['items']" in str(
    cluster_report["ansible.builtin.debug"]["msg"]
)
service_report = setup_by_name["Report existing ECS service details"]
assert service_report["loop"] == (
    "{{ existing_ecs_services.json['items'] | default([]) }}"
)
control_plane_report = setup_by_name[
    "Report existing ECS control plane details"
]
assert "item.dnsSuffix" in control_plane_report["ansible.builtin.debug"]["msg"]
assert "item.remoteRepoUrl" in control_plane_report["ansible.builtin.debug"]["msg"]

decision = setup_by_name["Determine whether phased ECS installation is required"]
decision_text = decision["ansible.builtin.set_fact"][
    "ecs_phased_install_required"
]
assert "existing_ecs_active_commands.json['items']" in decision_text

start = setup_by_name["Start existing ECS cluster services"]
assert "not (ecs_phased_install_required | bool)" in start["when"]

wrapper = (root / "ansible-playbooks/33_setup_ecs_cluster.yml").read_text()
assert "name: ecs" in wrapper
assert "tasks_from: setup_cluster" in wrapper
final_coredns = setup_by_name["Reconcile ECS CoreDNS forwarding order"]
assert final_coredns["vars"]["ecs_coredns_first_run_bootstrap"] is True
assert all(
    "ecs_coredns_reconciled_this_run" not in condition
    for condition in final_coredns["when"]
)

install = yaml.safe_load(
    (role_tasks / "ecs_install_control_plane.yml").read_text()
)
install_by_name = {task.get("name"): task for task in install}
adopted_read = install_by_name[
    "Read active ECS cluster commands for adopted control plane"
]
assert adopted_read["ansible.builtin.uri"]["url"].endswith(
    "/commands?view=full"
)
assert adopted_read["when"] == "ecs_control_plane_existing | bool"

install_compat = (
    root / "ansible-playbooks/common_tasks/ecs_install_control_plane.yml"
).read_text()
assert "name: ecs" in install_compat
assert "tasks_from: ecs_install_control_plane" in install_compat

wait = yaml.safe_load(
    (role_tasks / "ecs_wait_control_plane_first_run.yml").read_text()
)
wait_by_name = {task.get("name"): task for task in wait}
submitted_wait = wait_by_name[
    "Wait for submitted ECS control plane First Run command"
]
assert submitted_wait["rescue"][0]["ansible.builtin.import_tasks"] == (
    "ecs_first_run_failure_diagnostics.yml"
)
active_wait = wait_by_name[
    "Wait for active CM commands during adopted ECS First Run"
]
assert active_wait["ansible.builtin.include_tasks"] == (
    "{{ playbook_dir }}/common_tasks/wait_cm_api_command.yml"
)
assert active_wait["loop_control"]["loop_var"] == (
    "ecs_active_control_plane_command"
)
assert active_wait["vars"]["cm_api_command_id"] == (
    "{{ ecs_active_control_plane_command.id }}"
)

active_wait_index = next(
    index for index, task in enumerate(wait)
    if task.get("name")
    == "Wait for active CM commands during adopted ECS First Run"
)
service_wait_index = next(
    index for index, task in enumerate(wait)
    if task.get("name")
    == "Wait for adopted ECS First Run services after CoreDNS repair"
)
assert active_wait_index < service_wait_index

diagnostics = yaml.safe_load(
    (role_tasks / "ecs_first_run_failure_diagnostics.yml").read_text()
)
diagnostic_names = {task.get("name") for task in diagnostics}
assert "First Run diagnostics | Describe ingress-nginx controller" in (
    diagnostic_names
)
assert "First Run diagnostics | Read recent kube-system events" in (
    diagnostic_names
)
assert "First Run diagnostics | Read node TCP listeners" in diagnostic_names
assert "First Run diagnostics | Read node runtime process state" in (
    diagnostic_names
)
assert "First Run diagnostics | Read Istio ingress resources" in diagnostic_names
assert (
    "First Run diagnostics | Describe Istio ingress gateway deployment"
    in diagnostic_names
)
assert "First Run diagnostics | Read recent Istio ingress events" in diagnostic_names


def assert_no_no_log(value):
    if isinstance(value, dict):
        assert "no_log" not in value
        for nested in value.values():
            assert_no_no_log(nested)
    elif isinstance(value, list):
        for nested in value:
            assert_no_no_log(nested)


assert_no_no_log(submitted_wait)
assert_no_no_log(diagnostics)

wait_compat = (
    root / "ansible-playbooks/common_tasks/ecs_wait_control_plane_first_run.yml"
).read_text()
assert "name: ecs" in wait_compat
assert "tasks_from: ecs_wait_control_plane_first_run" in wait_compat

data_services = (
    role_tasks / "setup_data_services.yml"
).read_text()
assert "ecs_reconcile_coredns.yml" in data_services
assert "ecs_data_services_verify_dns.yml" in data_services
assert "ecs_reconcile_stale_cli_job.yml" in data_services
assert setup_text.index("ecs_data_services_runtime.yml") < setup_text.index(
    "ecs_reconcile_stale_cli_job.yml"
)

stale_cli_job = yaml.safe_load(
    (role_tasks / "ecs_reconcile_stale_cli_job.yml").read_text()
)
stale_cli_text = (
    role_tasks / "ecs_reconcile_stale_cli_job.yml"
).read_text()
stale_cli_by_name = {task.get("name"): task for task in stale_cli_job}
stale_cli_read = stale_cli_by_name["Stale CLI job | Read installer job"]
assert stale_cli_read["connection"] == "ssh"
assert stale_cli_read["delegate_to"] == (
    "{{ groups[ecs_cluster_master_group][0] }}"
)
stale_cli_delete = stale_cli_by_name[
    "Stale CLI job | Remove failed installer job after environment recovery"
]
assert (
    "ecs_control_plane_cli_job_environment_confirmed"
    in stale_cli_delete["when"][1]
)
assert "--wait=true" in stale_cli_delete["ansible.builtin.command"]["argv"]
assert "selectattr('type', 'equalto', 'Failed')" in stale_cli_text
assert "selectattr('status', 'equalto', 'True')" in stale_cli_text

print("ECS active First Run adoption checks passed")
PY
