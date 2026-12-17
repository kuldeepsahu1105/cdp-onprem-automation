#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "${repo_root}/Jenkinsfile" <<'PY'
from pathlib import Path
import re
import sys

jenkinsfile = Path(sys.argv[1]).read_text()
assert "TOOLS,AWS_CREDS,TFVARS,ANSIBLE_SYNTAX,INVENTORY" not in jenkinsfile
assert jenkinsfile.count("TOOLS,AWS_CREDS,TFVARS,INVENTORY") >= 2
assert "CM_REPO_USERNAME is required when CM_INSTALL is selected." in jenkinsfile
assert "CM_REPO_PASSWORD is required when CM_INSTALL is selected." in jenkinsfile
assert "CM_LICENSE_CONTENT is required when CM_INSTALL is selected" in jenkinsfile
assert "CM_LICENSE_CONTENT empty — CM phase uses agent *license* file or trial license." not in jenkinsfile
assert "archive creds may come from *info.txt or group_vars/all.yml." not in jenkinsfile
assert jenkinsfile.index("stage('Check Parameters')") < jenkinsfile.index("stage('Prepare Workspace')")


def function_body(name: str) -> str:
    match = re.search(
        rf"def {re.escape(name)}\([^)]*\) \{{(?P<body>.*?)\n\}}",
        jenkinsfile,
        re.DOTALL,
    )
    assert match, f"missing Jenkins helper {name}"
    return match.group("body")


parse_body = function_body("parseSelectedStages")
assert "csv instanceof Collection" in parse_body
assert "csv instanceof Object[]" in parse_body
assert ".getClass().isArray()" not in parse_body

canonical_body = function_body("canonicalizePipelineStages")
assert "!unique.contains(normalized)" in canonical_body
assert "orderedPipelineStageIds().findAll" in canonical_body

effective_body = function_body("effectivePipelineStages")
assert effective_body.count("canonicalizePipelineStages") >= 2
assert "addImplicitDeploymentStages(stages)" in effective_body

should_run_body = function_body("shouldRunAnsibleStage")
assert "PIPELINE_STAGES_RESOLVED" in should_run_body
assert "applyResolvedPipelineStages()" in should_run_body
assert "stage('ECS Cleanup — Destructive Rebuild')" in jenkinsfile
assert "runAnsibleDeployPhase('ecs_cleanup')" in jenkinsfile
assert "ECS_CLEANUP_CONFIRM=DELETE-ECS-CLUSTER-DATA" in jenkinsfile
assert "Use DRY_RUN=true for a preview without deletion." in jenkinsfile

resolved_body = function_body("applyResolvedPipelineStages")
assert "env.SELECTED_ANSIBLE_STAGES = cfg.selectedAnsibleStages" in resolved_body
assert "env.VALIDATE_ANSIBLE_SYNTAX = 'false'" in resolved_body
assert "env.PIPELINE_STAGES_RESOLVED = 'true'" in resolved_body

order = [
    "VALIDATE",
    "TERRAFORM",
    "ECS_CLEANUP",
    "PREREQS",
    "PORTAL",
    "MONITORING",
    "IDENTITY",
    "CM_INSTALL",
    "CM_TLS_KRB_LDAP",
    "CDH_INSTALL",
    "ECS_INSTALL",
    "ECS_POST_INSTALL_TASKS",
    "ECS_DATA_SERVICES",
    "STARTSTOP_AUTOMATION",
    "DESTROY_STACK",
]
aliases = {
    "CDH": "CDH_INSTALL",
    "ECS": "ECS_INSTALL",
    "ECS_POST_INSTALL": "ECS_POST_INSTALL_TASKS",
    "POST_INSTALL": "ECS_POST_INSTALL_TASKS",
    "DATA_SERVICES": "ECS_DATA_SERVICES",
    "DATASERVICES": "ECS_DATA_SERVICES",
    "CM_TLS": "CM_TLS_KRB_LDAP",
    "CM_TLS_KRB": "CM_TLS_KRB_LDAP",
    "TLS_KRB_LDAP": "CM_TLS_KRB_LDAP",
}


def effective(value):
    values = value if isinstance(value, (list, tuple)) else [value]
    normalized = []
    for item in values:
        for token in str(item).split(","):
            token = token.strip().upper().replace("-", "_")
            token = aliases.get(token, token)
            if token and token not in normalized:
                normalized.append(token)
    result = [stage for stage in order if stage in normalized]
    return [stage for stage in order if stage in result]


assert effective("ECS_INSTALL,ECS_DATA_SERVICES") == [
    "ECS_INSTALL",
    "ECS_DATA_SERVICES",
]
assert effective("VALIDATE,ECS_CLEANUP,IDENTITY,ECS_INSTALL") == [
    "VALIDATE",
    "ECS_CLEANUP",
    "IDENTITY",
    "ECS_INSTALL",
]
assert effective([" ecs ", "DATA_SERVICES", "ecs-install", "dataservices"]) == [
    "ECS_INSTALL",
    "ECS_DATA_SERVICES",
]
assert effective("PORTAL,MONITORING,PORTAL") == ["PORTAL", "MONITORING"]
assert effective("MONITORING") == ["MONITORING"]
assert effective("CDH_INSTALL,CM_TLS") == [
    "CM_TLS_KRB_LDAP",
    "CDH_INSTALL",
]
assert effective(effective("ECS_INSTALL,ECS_DATA_SERVICES")) == [
    "ECS_INSTALL",
    "ECS_DATA_SERVICES",
]

pvc_setup = (Path(sys.argv[1]).parent / "ansible-playbooks" / "pvc_setup.sh").read_text()
assert "ecs_data_services_sync_portal_routes=false" in pvc_setup
assert "ecs_data_services_sync_portal_routes=true" in pvc_setup
assert "_portal_actions_selected()" in pvc_setup
assert "ecs_cleanup|cleanup_ecs) run_phase_ecs_cleanup" in pvc_setup
assert "cleanup_cluster_services_remove_service_lib_dirs_input=true" in pvc_setup
assert 'ECS_CLEANUP_CONFIRM:-' in pvc_setup
assert "DELETE-ECS-CLUSTER-DATA" in pvc_setup

cleanup_playbook = (
    Path(sys.argv[1]).parent
    / "ansible-playbooks"
    / "98_cleanup_cluster_services.yml"
).read_text()
assert "Verify ECS runtime services are inactive after cleanup" in cleanup_playbook
assert "Require ingress host ports to be released after cleanup" in cleanup_playbook
assert "ECS cleanup left {{ item.item }} active" in cleanup_playbook
assert "ECS cleanup left ingress host port 80 or 443 occupied" in cleanup_playbook

print("Role branch Jenkins phase selection checks passed")
PY

python3 - "$repo_root/jenkins/scripts/validate-prereqs.sh" <<'PY'
from pathlib import Path
import sys

text = Path(sys.argv[1]).read_text()

assert "selected_ansible_syntax_playbooks()" in text
assert "add_playbook 10_setup_deployment_portal.yml" in text
assert "add_playbook 35_sync_deployment_portal_access.yml" in text
assert "MONITORING) add_playbook 32_setup_monitoring_stack.yml" in text
assert "IDENTITY) add_playbook 11_identity_setup.yml" in text
assert "CM_TLS_KRB_LDAP)" in text
assert "CDH_INSTALL) add_playbook 31_setup_base_cluster.yml" in text
assert "ECS_INSTALL) add_playbook 33_setup_ecs_cluster.yml" in text
assert "ECS_CLEANUP) add_playbook 98_cleanup_cluster_services.yml" in text
assert "add_playbook 37_run_ipaserver_ec2_startstop.yml" in text
assert "done < <(selected_ansible_syntax_playbooks)" in text
PY

is_enabled() {
  case "${1:-}" in
    true|TRUE|1|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

source <(
  sed -n \
    '/^selected_ansible_syntax_playbooks() {/,/^}$/p' \
    "$repo_root/jenkins/scripts/validate-prereqs.sh"
)

cd "$repo_root/ansible-playbooks"
mapfile -t portal_playbooks < <(
  SELECTED_ANSIBLE_STAGES="PORTAL,MONITORING" \
    RUN_STARTSTOP_AUTOMATION=true \
    selected_ansible_syntax_playbooks
)
[[ "${portal_playbooks[*]}" == \
  "10_setup_deployment_portal.yml 35_sync_deployment_portal_access.yml 32_setup_monitoring_stack.yml 37_run_ipaserver_ec2_startstop.yml" ]]
[[ " ${portal_playbooks[*]} " != *" 11_identity_setup.yml "* ]]

mapfile -t identity_playbooks < <(
  SELECTED_ANSIBLE_STAGES="IDENTITY" \
    RUN_STARTSTOP_AUTOMATION=false \
    selected_ansible_syntax_playbooks
)
[[ "${identity_playbooks[*]}" == "11_identity_setup.yml" ]]

mapfile -t full_playbooks < <(
  SELECTED_ANSIBLE_STAGES="" \
    RUN_STARTSTOP_AUTOMATION=false \
    selected_ansible_syntax_playbooks
)
[[ " ${full_playbooks[*]} " == *" ./10_setup_deployment_portal.yml "* ]]
[[ " ${full_playbooks[*]} " == *" ./11_identity_setup.yml "* ]]

echo "Selected Ansible syntax scope checks passed"
