#!/usr/bin/env bash
# Jenkins validation: tools, AWS credentials, config file, optional inventory.
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
LOG_DIR="${LOG_DIR:-$REPO_ROOT/jenkins/artifacts}"
mkdir -p "$LOG_DIR"
LOG_FILE="${LOG_FILE:-$LOG_DIR/validate-${BUILD_NUMBER:-local}.log}"
cd "$REPO_ROOT"

# shellcheck source=jenkins/scripts/validation-flags.sh
source "$REPO_ROOT/jenkins/scripts/validation-flags.sh"

log() { printf '[validate] %s\n' "$*" | tee -a "$LOG_FILE"; }
fail() { printf '[validate] ERROR: %s\n' "$*" >&2; exit 1; }

TFVARS_FILE="${TFVARS_FILE:-}"
if should_validate "${VALIDATE_TFVARS:-true}" "TFVARS"; then
  if [[ -z "$TFVARS_FILE" ]]; then
    if [[ -f .tfvars.yaml ]]; then TFVARS_FILE=".tfvars.yaml"
    elif [[ -f .tfvars.yml ]]; then TFVARS_FILE=".tfvars.yml"
    elif [[ -f .tfvars.env ]]; then TFVARS_FILE=".tfvars.env"
    else fail "No tfvars file found (.tfvars.yaml / .tfvars.env). Set TFVARS_FILE or add config to workspace."
    fi
  fi
  [[ -f "$TFVARS_FILE" ]] || fail "TFVARS_FILE not found: $TFVARS_FILE"
  export TFVARS_FILE
  log "Config file: $TFVARS_FILE"
else
  log "Skipping tfvars file check (VALIDATION_CHECKS)"
fi

if should_validate "${VALIDATE_TOOLS:-true}" "TOOLS"; then
  tools=(git jq aws python3)
  if is_enabled "${REQUIRE_TERRAFORM:-false}" || is_enabled "${RUN_DESTROY_STACK:-false}"; then
    tools+=(terraform)
  fi
  if is_enabled "${REQUIRE_ANSIBLE:-false}" || is_enabled "${RUN_STARTSTOP_AUTOMATION:-false}" || should_validate "${VALIDATE_ANSIBLE_SYNTAX:-false}" "ANSIBLE_SYNTAX"; then
    # shellcheck disable=SC1091
    source "$REPO_ROOT/jenkins/scripts/ensure-ansible.sh"
    export PATH="${HOME}/.local/bin:${PATH}"
    tools+=(ansible-playbook)
  fi
  for tool in "${tools[@]}"; do
    command -v "$tool" >/dev/null 2>&1 || fail "Required tool not found: $tool"
    log "OK tool: $tool ($(${tool} --version 2>&1 | head -1))"
  done
else
  log "Skipping tool checks"
fi

if should_validate "${VALIDATE_AWS:-true}" "AWS_CREDS"; then
  # shellcheck source=jenkins/scripts/aws-credential-check.sh
  source "$REPO_ROOT/jenkins/scripts/aws-credential-check.sh"
  aws_cred_diagnose | tee -a "$LOG_FILE"
  aws_verify_caller_identity | tee -a "$LOG_FILE" || fail "AWS credentials invalid — see [aws-creds] hints above (instance role may be overridden by stale Jenkins AWS_* env vars)"
  log "OK AWS credentials"
else
  log "Skipping AWS credential check"
fi

if should_validate "${VALIDATE_TFVARS:-true}" "TFVARS" && [[ -n "${TFVARS_FILE:-}" ]]; then
  # shellcheck source=scripts/lib/load_tfvars.sh
  source "$REPO_ROOT/scripts/lib/load_tfvars.sh"
  set -a
  load_tfvars
  set +a

  [[ -n "${ENVIRONMENT:-}" ]] || fail "ENVIRONMENT not set after loading tfvars"
  [[ -n "${AWS_REGION:-}" ]] || fail "AWS_REGION not set after loading tfvars"
  [[ -n "${OWNER:-}" ]] || fail "OWNER not set after loading tfvars (set in tfvars or Jenkins OWNER parameter)"
  log "OK tfvars loaded (environment=${ENVIRONMENT}, region=${AWS_REGION}, owner=${OWNER})"
  log "  infra: vpc_mode=${VPC_MODE:-USE_DEFAULT} create_vpc=${CREATE_VPC:-false} sg_mode=${SG_MODE:-CREATE_NEW} create_new_sg=${CREATE_NEW_SG:-false}"
  log "  names: keypair=${KEYPAIR_NAME:-n/a} sg=${EXISTING_SG_NAME:-${SG_NAME:-n/a}}"

  if should_validate "${VALIDATE_CLUSTER_DOMAIN:-true}" "CLUSTER_DOMAIN"; then
    log "Cluster domain (Ozone/Netty HDDS-16034) — user-supplied domains only"
    "$REPO_ROOT/jenkins/scripts/validate-cluster-domain.sh" | tee -a "$LOG_FILE" \
      || fail "Cluster domain failed Ozone/Netty hostname validation — use cldr.internal.arpa, *.home.arpa, or set cluster_domain_skip_ozone_hostname_validation for legacy brownfield"
  else
    log "Skipping cluster domain validation (VALIDATION_CHECKS)"
  fi

  if is_enabled "${REQUIRE_TERRAFORM:-false}"; then
    # shellcheck source=jenkins/scripts/aws-credential-check.sh
    source "$REPO_ROOT/jenkins/scripts/aws-credential-check.sh"
    aws_apply_instance_role_if_enabled
    # shellcheck source=jenkins/scripts/validate-aws-resources.sh
    source "$REPO_ROOT/jenkins/scripts/validate-aws-resources.sh"
    validate_aws_resources | tee -a "$LOG_FILE" || fail "AWS resource pre-check failed — fix the reported key pair, security group, or IAM permission issue"
  fi
fi

INVENTORY="${REPO_ROOT}/ansible-playbooks/inventory.ini"
if is_enabled "${REQUIRE_INVENTORY:-false}" || should_validate "${VALIDATE_INVENTORY:-false}" "INVENTORY"; then
  [[ -f "$INVENTORY" ]] || fail "inventory.ini required but missing at $INVENTORY (run Terraform first or provide inventory)"
  inventory_host_count="$(
    awk '
      /^[^#[:space:]]/ {
        for (i=2; i<=NF; i++) {
          if ($i ~ /^ansible_host=/) count++
        }
      }
      END { print count + 0 }
    ' "$INVENTORY"
  )"
  [[ "$inventory_host_count" -gt 0 ]] || fail "inventory.ini contains no hosts with ansible_host (select TERRAFORM for a fresh install or provide a populated inventory)"
  log "OK inventory: $INVENTORY (${inventory_host_count} host(s))"
fi

destroy_stack_only=false
if is_enabled "${RUN_DESTROY_STACK:-false}" && ! is_enabled "${REQUIRE_TERRAFORM:-false}" && ! is_enabled "${REQUIRE_ANSIBLE:-false}"; then
  destroy_stack_only=true
fi

selected_ansible_syntax_playbooks() {
  local selected="${SELECTED_ANSIBLE_STAGES:-}"
  local stage playbook
  local -a playbooks=() selected_stages=()

  add_playbook() {
    local playbook="$1" existing
    for existing in "${playbooks[@]}"; do
      [[ "$existing" == "$playbook" ]] && return 0
    done
    playbooks+=("$playbook")
  }

  if [[ -z "$selected" ]] && ! is_enabled "${RUN_STARTSTOP_AUTOMATION:-false}"; then
    find . -maxdepth 1 -name '[0-9]*.yml' -type f -print | sort
    return 0
  fi

  IFS=',' read -r -a selected_stages <<<"$selected"
  for stage in "${selected_stages[@]}"; do
    case "${stage//[[:space:]]/}" in
      PREREQS)
        for playbook in \
          00_setup_ssh_preqs.yml 01_install_collection.yml 02_set_hostname.yml \
          03_create_etc_hosts.yml 04_setup_autossh.yml 05_disable_selinux.yml \
          06_prereq_setup.yml 07_prereq_setup_002.yml 08_prereq_setup_003.yml \
          09_verify_os_prereqs.yml; do
          add_playbook "$playbook"
        done
        ;;
      PORTAL)
        add_playbook 10_setup_deployment_portal.yml
        add_playbook 35_sync_deployment_portal_access.yml
        ;;
      MONITORING) add_playbook 32_setup_monitoring_stack.yml ;;
      IDENTITY) add_playbook 11_identity_setup.yml ;;
      CM_INSTALL)
        for playbook in \
          20_setup_cm_repos.yml 22_download_repos.yml 23_setup_postgres.yml \
          24_start_cm.yml 25_verify_cm.yml 26_setup_cm_license.yml; do
          add_playbook "$playbook"
        done
        ;;
      CM_TLS_KRB_LDAP)
        for playbook in 27_setup_cm_autotls.yml 28_setup_cm_cms.yml 29_setup_cm_ldap.yml 30_setup_cm_krbs.yml; do
          add_playbook "$playbook"
        done
        ;;
      CDH_INSTALL) add_playbook 31_setup_base_cluster.yml ;;
      ECS_INSTALL) add_playbook 33_setup_ecs_cluster.yml ;;
      ECS_POST_INSTALL_TASKS) add_playbook 34_setup_ecs_post_install.yml ;;
      ECS_DATA_SERVICES) add_playbook 34_setup_ecs_data_services.yml ;;
      ECS_CLEANUP) add_playbook 98_cleanup_cluster_services.yml ;;
    esac
  done

  if is_enabled "${RUN_STARTSTOP_AUTOMATION:-false}"; then
    add_playbook 37_run_ipaserver_ec2_startstop.yml
  fi

  printf '%s\n' "${playbooks[@]}"
}

# Fast PyYAML parse (no inventory/ansible); catches broken when: list items before syntax-check.
if [[ "$destroy_stack_only" == true ]]; then
  log "Skipping Ansible YAML/contract checks (DESTROY_STACK-only build)"
elif command -v python3 >/dev/null 2>&1; then
  "$REPO_ROOT/jenkins/scripts/validate-ansible-yaml.sh" | tee -a "$LOG_FILE"
  "$REPO_ROOT/jenkins/scripts/validate-ansible-contracts.sh" 2>&1 | tee -a "$LOG_FILE"
else
  log "Skipping Ansible YAML parse (python3 not available)"
fi

if should_validate "${VALIDATE_ANSIBLE_SYNTAX:-false}" "ANSIBLE_SYNTAX"; then
  # shellcheck disable=SC1091
  source "$REPO_ROOT/jenkins/scripts/ensure-ansible.sh"
  export PATH="${HOME}/.local/bin:${PATH}"
  log "Ansible syntax check for selected pipeline stages (ansible-playbooks/)"
  cd "$REPO_ROOT/ansible-playbooks"
  while IFS= read -r pb; do
    [[ -n "$pb" ]] || continue
    ansible-playbook --syntax-check "$pb" >/dev/null
    log "  syntax OK: $(basename "$pb")"
  done < <(selected_ansible_syntax_playbooks)
else
  log "Skipping Ansible syntax check"
fi

log "Validation completed successfully"
