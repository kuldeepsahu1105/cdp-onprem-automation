#!/usr/bin/env bash
# Cloudera CDP on-prem deployment driver.
# Works from Mac or Linux, remote laptop or cluster node (cldr-mngr / ipaserver).
#
# Usage:
#   DEPLOY_PHASE=1 ./pvc_setup.sh          # prerequisites only (default)
#   DEPLOY_PHASE=2 ./pvc_setup.sh          # identity (FreeIPA or AD auto-detect)
#   DEPLOY_PHASE=3 ./pvc_setup.sh          # CM install
#   DEPLOY_PHASE=all ./pvc_setup.sh        # full flow
#   CONTROL_MODE=local ./pvc_setup.sh      # running on a host in inventory.ini
#   ANSIBLE_PRIVATE_KEY=~/.ssh/id_rsa ./pvc_setup.sh
# SSH key required for Ansible: *.pem or id_rsa in this dir, ~/.ssh/id_rsa, or ANSIBLE_PRIVATE_KEY
#   DRY_RUN=true ./pvc_setup.sh            # ansible --check --diff (no changes applied)
#   ./pvc_setup.sh --dry-run               # same as DRY_RUN=true
#   ./pvc_setup.sh --help                  # usage

set -euo pipefail

WRAPPER_SHOW_HELP=false
for arg in "$@"; do
  case "$arg" in
    --help|-h) WRAPPER_SHOW_HELP=true ;;
    --dry-run|-n) export DRY_RUN=true ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# shellcheck source=../scripts/lib/portable.sh
source "$REPO_ROOT/scripts/lib/portable.sh"
# shellcheck source=../scripts/lib/ansible_env.sh
source "$REPO_ROOT/scripts/lib/ansible_env.sh"
# shellcheck source=../scripts/lib/ansible_group_vars_overrides.sh
source "$REPO_ROOT/scripts/lib/ansible_group_vars_overrides.sh"
# shellcheck source=../scripts/lib/ui.sh
source "$REPO_ROOT/scripts/lib/ui.sh"
# shellcheck source=../scripts/lib/wrapper_info.sh
source "$REPO_ROOT/scripts/lib/wrapper_info.sh"

if [[ "${WRAPPER_SHOW_HELP:-false}" == "true" ]]; then
  cat <<'EOF'
pvc_setup.sh — Cloudera PVC Ansible deployment driver

Usage:
  DEPLOY_PHASE=1 ./pvc_setup.sh
  DRY_RUN=true DEPLOY_PHASE=1 ./pvc_setup.sh
  ./pvc_setup.sh --dry-run

Options:
  --dry-run, -n    Ansible --check --diff (no changes)
  --help, -h       Show this help

Environment:
  DEPLOY_PHASE     1|2|3|cm_tls|cdh|portal|monitoring|ecs_cleanup|ecs|6|7|8|4|5|all|destroy_stack
  DESTROY_STACK_CONFIRM   true — required for terraform destroy (DRY_RUN=true = destroy plan only)
  CLEANUP_BEFORE_DESTROY  true — run 99_cleanup.yml (cleanup_e2e) before terraform destroy
  ANSIBLE_RUN_SSH_PREQS   auto|true|false (default auto) — 00_setup_ssh_preqs on phase 1/all only
  DEPLOYMENT_PORTAL_REFRESH true|false (default false) — sync portal credentials/access from non-portal phases
  MONITORING_STACK_ENABLED  true|false (default true) — portal + Grafana/Prometheus bootstrap
  DEPLOYMENT_PORTAL_ENABLED true|false (default true)
  ECS_DATA_SERVICES_DEPLOY_ENABLED true|false — run 34_setup_ecs_data_services.yml (phase 5/7)
  ECS post-install phase 8 — machine user/API key, IAM/LDAP roles, portal credential sync (rechecks console)
  ECS_DEPLOY_CDW / ECS_DEPLOY_CDE / ECS_DEPLOY_CAI / ECS_DEPLOY_CAI_REGISTRY — select services for playbook 34
  ECS_LDAP_ENABLED / ECS_LDAP_ADMIN_USER_ENABLED — optional ECS control plane LDAP + <prefix>admin IAM user
  DRY_RUN          true|false
  CONTROL_MODE     auto|local|remote
  ANSIBLE_PRIVATE_KEY  SSH key: .pem/id_rsa in ansible-playbooks/, ~/.ssh/id_rsa, or explicit path
  CM_INFO_FILE         *info.txt with archive login:/password: (phase 3)
  CM_REPO_USERNAME     Archive creds — alternative to info file or all.yml
  CM_REPO_PASSWORD     Archive creds — alternative to info file or all.yml
  CM_LICENSE_CONTENT   License file body when no *license* file on disk (pipeline license textarea)
  LICENSE_FILE         Path to license file (set by Ansible controller or manually)

Run from: ansible-playbooks/ inside a git clone (needs ../scripts/lib/ui.sh)
EOF
  exit 0
fi

ensure_bash
ensure_ansible_cli
jenkins_prepare_log_output
ansible_configure_output

DEPLOY_PHASE="${DEPLOY_PHASE:-1}"
CONTROL_MODE="$(detect_control_mode "$SCRIPT_DIR/inventory.ini")"

# Caddy / deployment portal stack (ops reverse proxy) — DEPLOYMENT_PORTAL_ENABLED (monitoring is separate).
_portal_enabled() {
  [[ "${DEPLOYMENT_PORTAL_ENABLED:-true}" == "true" || "${DEPLOYMENT_PORTAL_ENABLED:-true}" == "1" ]]
}
_caddy_vhosts_enabled() {
  [[ "${CADDY_VHOST_ENABLED:-false}" == "true" || "${CADDY_VHOST_ENABLED:-false}" == "1" ]]
}
_monitoring_enabled() {
  [[ "${MONITORING_STACK_ENABLED:-true}" == "true" || "${MONITORING_STACK_ENABLED:-true}" == "1" ]]
}

_pipeline_stage_selected() {
  local stage="${1:-}"
  [[ -n "$stage" && ",${SELECTED_ANSIBLE_STAGES:-}," == *",${stage},"* ]]
}

_identity_phase_will_run() {
  [[ "$DEPLOY_PHASE" == "all" || "$DEPLOY_PHASE" == "full" ]] \
    || _pipeline_stage_selected "IDENTITY"
}

_monitoring_phase_will_run() {
  _monitoring_enabled \
    && {
      [[ "$DEPLOY_PHASE" == "all" || "$DEPLOY_PHASE" == "full" ]] \
        || _pipeline_stage_selected "MONITORING"
    }
}

ARCH_ANSIBLE_ARGS=()
if [[ "${CPU_ARCHITECTURE:-x86_64}" == "arm64" ]]; then
  ARCH_ANSIBLE_ARGS+=(-e "target_cpu_architecture=arm64")
  ARCH_ANSIBLE_ARGS+=(-e "ecs_deploy_on_arm64=${ECS_DEPLOY_ON_ARM64:-false}")
fi
if [[ "$CONTROL_MODE" == "local" ]]; then
  ARCH_ANSIBLE_ARGS+=(-e "ansible_user=root")
fi
ARCH_ANSIBLE_ARGS+=(-e "ansible_control_mode=${CONTROL_MODE}")

print_banner() {
  if is_dry_run; then
    ui_warn "Dry run enabled — Ansible will use --check --diff (no changes applied)."
    ui_warn "CM API playbooks (31/33) may still perform live API calls; use DEPLOY_PHASE=1-3 to limit scope."
  fi
}

run_playbook() {
  local -a playbooks=()
  while (($#)) && [[ "$1" == *.yml ]]; do
    playbooks+=("$1")
    shift
  done
  local label="${playbooks[0]}"
  if ((${#playbooks[@]} > 1)); then
    label="${playbooks[*]}"
  fi
  ui_playbook_header "$label" start
  if is_dry_run; then
    ui_info "Dry-run — Ansible --check --diff (no changes applied)"
  fi
  # Collections ensured at script start; skip imported ensure_collections.yml in each playbook.
  if ansible-playbook "${playbooks[@]}" "${ANSIBLE_PLAYBOOK_ARGS[@]}" "${ARCH_ANSIBLE_ARGS[@]}" \
    --skip-tags collections "$@"; then
    ui_playbook_header "$label" end
  else
    local rc=$?
    ui_playbook_header "$label" end failed
    ui_err "PLAYBOOK FAILED: ${label} (exit ${rc})"
    return "$rc"
  fi
}

cd "$SCRIPT_DIR"
apply_ansible_group_vars_overrides "$REPO_ROOT" "$SCRIPT_DIR"

if [[ "${PVC_SETUP_FROM_WRAPPER:-0}" == "1" ]]; then
  ui_subsection "Playbook execution (pvc_setup.sh)" "📜"
  if is_dry_run; then
    ui_warn "Dry run enabled — Ansible will use --check --diff (no changes applied)."
    ui_warn "CM API playbooks (31/33) may still perform live API calls; use DEPLOY_PHASE=1-3 to limit scope."
  fi
else
  wrapper_print_identity "Cloudera Private Cloud Deployment (pvc_setup.sh)" "$REPO_ROOT" "$REPO_ROOT/scripts/lib"
  ui_kv "Phase" "${DEPLOY_PHASE}" "🔢"
  ui_kv "Control mode" "${CONTROL_MODE}" "🎚"
  ui_kv "CPU" "${CPU_ARCHITECTURE:-x86_64}" "💻"
  print_banner
fi

PRIVATE_KEY="$(resolve_private_key "$SCRIPT_DIR")"
if [[ "${PVC_SETUP_FROM_WRAPPER:-0}" != "1" ]]; then
  ui_note_ssh_key_requirement
fi
ui_kv "SSH private key" "$PRIVATE_KEY" "🔑"

if ! is_dry_run; then
  patch_ansible_private_key_in_group_vars "$SCRIPT_DIR" "$PRIVATE_KEY"
fi

needs_license() {
  case "$DEPLOY_PHASE" in
    3|cm|phase3|cm_tls|cm_tls_krb_ldap|cdh|cdh_install|4|cluster|phase4|5|ecs|phase5|all|full) return 0 ;;
    *) return 1 ;;
  esac
}

if needs_license; then
  materialize_cm_license_content "$SCRIPT_DIR"
  if LICENSE_KEY="$(resolve_license_file "$SCRIPT_DIR" 2>/dev/null)"; then
    if ! is_dry_run; then
      ensure_license_txt "$SCRIPT_DIR" "$LICENSE_KEY"
    fi
    ui_kv "License file" "$LICENSE_KEY" "📜"
  else
    ui_info "No license file in ansible-playbooks/ — CM may use trial license or group_vars/all.yml"
  fi
fi

load_cm_repo_credentials "$SCRIPT_DIR" || true
if [[ -n "${CM_REPO_USERID:-}" ]]; then
  ui_kv "CM archive user" "$CM_REPO_USERID" "👤"
fi

ANSIBLE_PLAYBOOK_ARGS=()
while IFS= read -r ansible_arg; do
  [[ -n "$ansible_arg" ]] && ANSIBLE_PLAYBOOK_ARGS+=("$ansible_arg")
done < <(ansible_extra_args "$PRIVATE_KEY")

# Same helper as ensure_collections.yml / manual playbooks (no-op when already installed).
if _ansible_requirements_collections_present "$SCRIPT_DIR/requirements.yml"; then
  ui_info "Ansible collections already installed — skipping galaxy (requirements.yml)"
else
  ui_step "Install Ansible collections" "📦"
fi
ansible_install_collections_if_needed "$SCRIPT_DIR/requirements.yml"

_should_run_ssh_preqs() {
  case "${ANSIBLE_RUN_SSH_PREQS:-auto}" in
    true|1|yes) return 0 ;;
    false|0|no) return 1 ;;
    auto)
      case "$DEPLOY_PHASE" in
        1|prereq|phase1|prereqs|all|full) return 0 ;;
        *) return 1 ;;
      esac
      ;;
    *)
      ui_warn "Unknown ANSIBLE_RUN_SSH_PREQS=${ANSIBLE_RUN_SSH_PREQS} — treating as auto"
      case "$DEPLOY_PHASE" in
        1|prereq|phase1|prereqs|all|full) return 0 ;;
        *) return 1 ;;
      esac
      ;;
  esac
}

if _should_run_ssh_preqs; then
  # SSH pre-reqs: include ipaserver when that group has hosts (FreeIPA); skip for AD-only inventory
  if grep -A30 '^\[ipaserver\]' "$SCRIPT_DIR/inventory.ini" | grep -qE '^[^#[:space:]]'; then
    SSH_LIMIT="${ANSIBLE_LIMIT_SSH:-all}"
  else
    SSH_LIMIT="${ANSIBLE_LIMIT_SSH:-all:!ipaserver}"
  fi
  ui_section "SSH prerequisites" "🔐"
  ui_kv "Limit" "$SSH_LIMIT" "🎯"
  ui_playbook_header "00_setup_ssh_preqs.yml" start
  if ansible-playbook 00_setup_ssh_preqs.yml "${ANSIBLE_PLAYBOOK_ARGS[@]}" --limit "$SSH_LIMIT"; then
    ui_playbook_header "00_setup_ssh_preqs.yml" end
  else
    rc=$?
    ui_playbook_header "00_setup_ssh_preqs.yml" end failed
    ui_err "PLAYBOOK FAILED: 00_setup_ssh_preqs.yml (exit ${rc})"
    exit "$rc"
  fi
else
  ui_info "Skipping 00_setup_ssh_preqs.yml (DEPLOY_PHASE=${DEPLOY_PHASE}, ANSIBLE_RUN_SSH_PREQS=${ANSIBLE_RUN_SSH_PREQS:-auto})"
fi

run_phase_destroy_stack() {
  local _phase="destroy_stack — teardown (optional Ansible 99, then terraform destroy)"
  ui_phase_header "$_phase"
  case "${CLEANUP_BEFORE_DESTROY:-false}" in
    1|true|yes|TRUE|YES|on|ON)
      ui_step "Ansible cleanup before destroy" "🧹"
      run_playbook 99_cleanup.yml \
        -e cleanup_enabled=true \
        -e cleanup_confirm=true \
        -e cleanup_e2e=true
      ;;
    *)
      ui_info "Skipping 99_cleanup.yml (set CLEANUP_BEFORE_DESTROY=true to run e2e cleanup first)"
      ;;
  esac
  export DESTROY_STACK_CONFIRM="${DESTROY_STACK_CONFIRM:-false}"
  if [[ ! -x "$REPO_ROOT/clone_and_run_terraform_destroy.sh" ]]; then
    chmod +x "$REPO_ROOT/clone_and_run_terraform_destroy.sh" 2>/dev/null || true
  fi
  bash "$REPO_ROOT/clone_and_run_terraform_destroy.sh"
  ui_phase_footer "$_phase"
}

if [[ "$DEPLOY_PHASE" == destroy_stack || "$DEPLOY_PHASE" == destroy || "$DEPLOY_PHASE" == terraform_destroy ]]; then
  run_phase_destroy_stack
  if [[ "${PVC_SETUP_FROM_WRAPPER:-}" != "1" ]]; then
    if is_dry_run; then
      ui_done "Phase destroy_stack dry run completed (destroy plan only)"
    else
      ui_done "Phase destroy_stack completed"
    fi
  fi
  exit 0
fi

run_phase_1() {
  local _phase="1 — OS prerequisites (playbooks 01–09)"
  ui_phase_header "$_phase"
  run_playbook 01_install_collection.yml
  run_playbook 02_set_hostname.yml
  run_playbook 03_create_etc_hosts.yml
  run_playbook 04_setup_autossh.yml
  run_playbook 05_disable_selinux.yml
  run_playbook 06_prereq_setup.yml
  run_playbook 07_prereq_setup_002.yml
  run_playbook 08_prereq_setup_003.yml
  run_playbook 09_verify_os_prereqs.yml
  ui_phase_footer "$_phase"
}

run_phase_portal() {
  local _phase="deployment portal bootstrap (playbook 10)"
  ui_phase_header "$_phase"
  if ! _portal_enabled; then
    ui_warn "DEPLOY_PHASE=portal will not install Caddy/pgAdmin (DEPLOYMENT_PORTAL_ENABLED is off)."
  fi
  _run_deployment_portal_bootstrap
  if _identity_phase_will_run; then
    ui_info "Deferring EC2 start/stop helper installation to the selected IDENTITY phase."
  else
    _install_ipaserver_ec2_startstop
  fi
  ui_phase_footer "$_phase"
}

run_phase_2() {
  local _phase="2 — Identity (FreeIPA / AD)"
  ui_phase_header "$_phase"
  # 11_identity_setup.yml imports detect_identity.yml as its own first play — do not
  # run detect_identity.yml here too (was a duplicate assert+debug on every identity run).
  _install_ipaserver_ec2_startstop
  run_playbook 11_identity_setup.yml
  ui_phase_footer "$_phase"
}

run_phase_3() {
  local _phase="3 — Cloudera Manager install"
  ui_phase_header "$_phase"
  local cm_user="${CM_REPO_USERID:-${CM_REPO_USERNAME:-}}"
  local cm_pass="${CM_REPO_PASSWD:-${CM_REPO_PASSWORD:-}}"
  local cm_extra=()
  local cm_repo_source="public"
  local vars_file configured_repo_source
  # Match Ansible precedence: defaults first, then operator config, then environment.
  for vars_file in group_vars/all.yml config.yml; do
    [[ -f "$vars_file" ]] || continue
    configured_repo_source="$(awk -F': *' '/^cm_repo_source:/ {gsub(/["'\'']/, "", $2); print $2; exit}' "$vars_file")"
    cm_repo_source="${configured_repo_source:-$cm_repo_source}"
  done
  cm_repo_source="${CM_REPO_SOURCE:-$cm_repo_source}"
  if [[ -n "$cm_user" && -n "$cm_pass" ]]; then
    cm_extra=(-e "cm_repo_username=$cm_user" -e "cm_repo_password=$cm_pass")
  fi
  if [[ "$cm_repo_source" == "internal" ]]; then
    run_playbook 20_setup_cm_repos.yml "${cm_extra[@]}"
  else
    run_playbook 22_download_repos.yml "${cm_extra[@]}"
  fi
  run_playbook 23_setup_postgres.yml "${cm_extra[@]}"
  run_playbook 24_start_cm.yml "${cm_extra[@]}"
  # CM URL/API verify runs here (25) — not in deployment portal refresh (35).
  run_playbook 25_verify_cm.yml 26_setup_cm_license.yml -e ansible_become=false
  ui_phase_footer "$_phase"
}

run_phase_cm_tls() {
  local _phase="CM Auto-TLS, CMS, LDAP, Kerberos (Labs order)"
  ui_phase_header "$_phase"
  # Root SSH mesh: playbook 04 runs in PREREQS (phase 1) only — required before CM Auto-TLS (27).
  # CM API health waits (fetch /api/version then /api/<slug>/version) run in 27+ — not portal refresh.
  # Order matches Cloudera Labs: cm_autotls → cm_service (CMS) → external_auth (LDAP) → cm_kerberos.
  run_playbook 27_setup_cm_autotls.yml
  # Keep the post-Auto-TLS steps in one Ansible process so LDAP and Kerberos reuse
  # the stable API endpoint resolved by CMS. Each numbered playbook remains standalone.
  run_playbook 28_setup_cm_cms.yml 29_setup_cm_ldap.yml 30_setup_cm_krbs.yml
  ui_phase_footer "$_phase"
}

run_phase_cdh() {
  local _phase="CDH base cluster"
  local cm_user="${CM_REPO_USERID:-${CM_REPO_USERNAME:-}}"
  local cm_pass="${CM_REPO_PASSWD:-${CM_REPO_PASSWORD:-}}"
  local cm_extra=()
  ui_phase_header "$_phase"
  if [[ -n "$cm_user" && -n "$cm_pass" ]]; then
    cm_extra=(-e "cm_repo_username=$cm_user" -e "cm_repo_password=$cm_pass")
  fi
  run_playbook 31_setup_base_cluster.yml "${cm_extra[@]}"
  _maybe_refresh_deployment_portal "portal,ipa,identity,cdh,monitoring"
  ui_phase_footer "$_phase"
}

run_phase_monitoring() {
  if ! _monitoring_enabled; then
    ui_info "MONITORING_STACK_ENABLED=false — skipping 32_setup_monitoring_stack.yml"
    return 0
  fi
  local _phase="Monitoring stack (Grafana / Prometheus)"
  ui_phase_header "$_phase"
  # Playbook 32 owns exporter enrollment, monitoring deployment, and its required
  # Caddy route update. Do not run portal playbooks 10 or 35 from this phase.
  run_playbook 32_setup_monitoring_stack.yml
  ui_phase_footer "$_phase"
}

# Legacy name: phase 4 = CM security + CDH base (no ECS).
run_phase_4() {
  run_phase_cm_tls
  run_phase_cdh
}

_portal_extra_args() {
  local extra=()
  if _monitoring_enabled; then
    extra+=(-e monitoring_stack_enabled=true)
  else
    extra+=(-e monitoring_stack_enabled=false)
  fi
  if _portal_enabled; then
    extra+=(-e deployment_portal_enabled=true)
    if _caddy_vhosts_enabled; then
      extra+=(-e caddy_vhost_enabled=true)
    else
      extra+=(-e caddy_vhost_enabled=false)
    fi
  else
    extra+=(-e deployment_portal_enabled=false)
    extra+=(-e caddy_vhost_enabled=false)
  fi
  printf '%s\0' "${extra[@]}"
}

_run_deployment_portal_bootstrap() {
  if ! _portal_enabled; then
    ui_warn "Portal bootstrap skipped: set DEPLOYMENT_PORTAL_ENABLED=true to install Caddy/pgAdmin on ipaserver."
    return 0
  fi
  local portal_extra=()
  while IFS= read -r -d '' arg; do portal_extra+=("$arg"); done < <(_portal_extra_args)
  portal_extra+=(-e monitoring_stack_enabled=false)
  portal_extra+=(-e deployment_portal_install_required=true)
  run_playbook 10_setup_deployment_portal.yml "${portal_extra[@]}"
}

# EC2 start/stop helper on ipaserver (playbook 36). Independent of FreeIPA success.
_install_ipaserver_ec2_startstop() {
  run_playbook 36_install_ipaserver_ec2_startstop.yml
}

_portal_refresh_explicitly_enabled() {
  [[ "${DEPLOYMENT_PORTAL_REFRESH:-false}" == "true" || "${DEPLOYMENT_PORTAL_REFRESH:-false}" == "1" ]]
}

_portal_actions_selected() {
  _portal_refresh_explicitly_enabled \
    || _pipeline_stage_selected "PORTAL" \
    || [[ "$DEPLOY_PHASE" == "all" || "$DEPLOY_PHASE" == "full" ]]
}

# Sync credentials/access metadata only; deployed portal services remain untouched.
_maybe_sync_deployment_portal_access() {
  if ! _portal_actions_selected; then
    return 0
  fi
  _run_deployment_portal_access_sync
}

_maybe_refresh_deployment_portal() {
  local milestones="${1:-portal,ipa,identity,cdh,monitoring,ecs}"
  if ! _portal_actions_selected; then
    return 0
  fi
  _run_deployment_portal_refresh "$milestones"
}

_run_deployment_portal_refresh() {
  local milestones="${1:-}"
  if ! _portal_enabled; then
    return 0
  fi
  local portal_extra=()
  while IFS= read -r -d '' arg; do portal_extra+=("$arg"); done < <(_portal_extra_args)
  if [[ -n "$milestones" ]]; then
    portal_extra+=(-e "deployment_portal_verify_milestones=${milestones}")
  fi
  if run_playbook 35_refresh_deployment_portal.yml "${portal_extra[@]}"; then
    return 0
  fi
  ui_warn "Portal refresh failed — running full portal bootstrap (10)."
  _run_deployment_portal_bootstrap
}

_run_deployment_portal_access_sync() {
  if ! _portal_enabled; then
    return 0
  fi
  local portal_extra=()
  while IFS= read -r -d '' arg; do portal_extra+=("$arg"); done < <(_portal_extra_args)
  run_playbook 35_sync_deployment_portal_access.yml "${portal_extra[@]}"
}

_is_true() {
  case "${1:-}" in
    true|TRUE|1|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

_run_ecs_data_services() {
  local ds_enabled=false
  local ds_extra=()
  local post_install_selected=false
  if _pipeline_stage_selected "ECS_POST_INSTALL_TASKS"; then
    post_install_selected=true
    ds_extra+=(
      -e ecs_ldap_enabled=false
      -e ecs_ldap_admin_user_enabled=false
      -e ecs_ldap_resolve_environment_flags=false
      -e ecs_data_services_configure_ldap=false
    )
    ui_info "ECS LDAP/IAM convergence already belongs to ECS_POST_INSTALL_TASKS; Data Services will not repeat it."
  fi
  if _is_true "${ECS_DATA_SERVICES_DEPLOY_ENABLED:-false}"; then
    ds_enabled=true
  fi
  if _is_true "${ECS_DEPLOY_CDW:-false}"; then
    ds_enabled=true
    ds_extra+=(-e ecs_deploy_cdw=true)
  fi
  if _is_true "${ECS_DEPLOY_CDE:-false}"; then
    ds_enabled=true
    ds_extra+=(-e ecs_deploy_cde=true)
  fi
  if _is_true "${ECS_DEPLOY_CAI:-false}"; then
    ds_enabled=true
    ds_extra+=(-e ecs_deploy_cai=true)
  fi
  if _is_true "${ECS_DEPLOY_CAI_REGISTRY:-false}"; then
    ds_enabled=true
    ds_extra+=(-e ecs_deploy_cai_registry=true)
  fi
  if ! $post_install_selected && _is_true "${ECS_LDAP_ENABLED:-false}"; then
    ds_enabled=true
    ds_extra+=(-e ecs_ldap_enabled=true)
  fi
  if ! $post_install_selected && _is_true "${ECS_LDAP_ADMIN_USER_ENABLED:-false}"; then
    ds_enabled=true
    ds_extra+=(-e ecs_ldap_admin_user_enabled=true)
  fi
  if ! $ds_enabled; then
    return 0
  fi
  if _portal_actions_selected; then
    ds_extra+=(-e ecs_data_services_sync_portal_routes=true)
  else
    ds_extra+=(-e ecs_data_services_sync_portal_routes=false)
  fi
  ds_extra+=(-e ecs_data_services_deploy_enabled=true)
  run_playbook 34_setup_ecs_data_services.yml "${ds_extra[@]}"
}

_run_ecs_post_install() {
  run_playbook 34_setup_ecs_post_install.yml
  _maybe_refresh_deployment_portal "portal,ipa,identity,cdh,monitoring,ecs"
}

run_phase_6() {
  local _phase="6 — Deployment portal refresh (playbook 35)"
  ui_phase_header "$_phase"
  _run_deployment_portal_refresh "portal,ipa,identity,cdh,monitoring,ecs"
  ui_phase_footer "$_phase"
}

run_phase_7() {
  local _phase="7 — ECS data services (playbook 34)"
  ui_phase_header "$_phase"
  _run_ecs_data_services
  _maybe_refresh_deployment_portal "portal,ipa,identity,cdh,monitoring,ecs"
  ui_phase_footer "$_phase"
}

run_phase_8() {
  local _phase="8 — ECS post-install tasks"
  ui_phase_header "$_phase"
  _run_ecs_post_install
  ui_phase_footer "$_phase"
}

run_phase_ecs_cleanup() {
  local _phase="ECS cleanup — destructive service rebuild"
  local execute=true
  local confirm="DELETE-CLUSTER-SERVICE-DATA"
  ui_phase_header "$_phase"
  if is_dry_run; then
    execute=false
    confirm=""
    ui_info "Dry-run selected — previewing ECS cleanup without deleting state."
  elif [[ "${ECS_CLEANUP_CONFIRM:-}" != "DELETE-ECS-CLUSTER-DATA" ]]; then
    ui_err "ECS cleanup requires ECS_CLEANUP_CONFIRM=DELETE-ECS-CLUSTER-DATA."
    return 2
  fi
  run_playbook 98_cleanup_cluster_services.yml \
    -e cleanup_cluster_services_scope_input=ecs \
    -e "cleanup_cluster_services_execute_input=${execute}" \
    -e cleanup_cluster_services_remove_service_lib_dirs_input=true \
    -e "cleanup_cluster_services_confirm_input=${confirm}"
  ui_phase_footer "$_phase"
}

run_phase_5() {
  local _phase="5 — ECS cluster install"
  local ecs_extra=()
  ui_phase_header "$_phase"
  if _pipeline_stage_selected "ECS_POST_INSTALL_TASKS"; then
    ecs_extra+=(-e ecs_run_post_install_inline=false)
    ui_info "Deferring IAM/LDAP, credentials, and portal refresh to ECS_POST_INSTALL_TASKS"
  fi
  run_playbook 33_setup_ecs_cluster.yml "${ecs_extra[@]}"
  if ! _pipeline_stage_selected "ECS_POST_INSTALL_TASKS"; then
    _maybe_sync_deployment_portal_access
  fi
  if _pipeline_stage_selected "ECS_DATA_SERVICES"; then
    ui_info "Deferring playbook 34 data services to the selected ECS_DATA_SERVICES stage"
  elif _pipeline_stage_selected "ECS_POST_INSTALL_TASKS"; then
    ui_info "Skipping legacy inline playbook 34; select ECS_DATA_SERVICES when data services are required"
  else
    # Preserve standalone/backward-compatible phase-5 behavior.
    _run_ecs_data_services
  fi
  if ! _pipeline_stage_selected "ECS_POST_INSTALL_TASKS"; then
    _maybe_refresh_deployment_portal "portal,ipa,identity,cdh,monitoring,ecs"
  fi
  ui_phase_footer "$_phase"
}

case "$DEPLOY_PHASE" in
  1|prereq|phase1|prereqs) run_phase_1 ;;
  2|identity|phase2) run_phase_2 ;;
  3|cm|phase3|cm_install) run_phase_3 ;;
  cm_tls|cm_tls_krb_ldap|tls|krb|ldap) run_phase_cm_tls ;;
  cdh|cdh_install|cdh_base|base) run_phase_cdh ;;
  portal|deployment_portal) run_phase_portal ;;
  monitoring|monitor) run_phase_monitoring ;;
  ecs_cleanup|cleanup_ecs) run_phase_ecs_cleanup ;;
  4|cluster|phase4) run_phase_4 ;;
  5|ecs|phase5) run_phase_5 ;;
  6|portal_refresh|phase6) run_phase_6 ;;
  7|dataservices|ds|phase7) run_phase_7 ;;
  8|ecs_post_install|post_install|phase8) run_phase_8 ;;
  all|full)
    run_phase_1
    sleep 5
    if _portal_enabled; then
      run_phase_portal
      sleep 5
      if _monitoring_enabled; then
        run_phase_monitoring
        sleep 5
      fi
    fi
    run_phase_2
    sleep 5
    run_phase_3
    sleep 5
    run_phase_cm_tls
    sleep 5
    run_phase_cdh
    sleep 5
    run_phase_5
    ;;
  *)
    ui_err "Unknown DEPLOY_PHASE=$DEPLOY_PHASE (use 1|2|3|cm_tls|cdh|portal|monitoring|ecs_cleanup|ecs|6|7|8|all|destroy_stack or prereq|identity|cm_install|…)"
    exit 1
    ;;
esac

if [[ "${PVC_SETUP_FROM_WRAPPER:-}" != "1" ]]; then
  if is_dry_run; then
    ui_done "Phase ${DEPLOY_PHASE} dry run completed (no changes applied)"
  elif [[ "$DEPLOY_PHASE" == "portal" || "$DEPLOY_PHASE" == "deployment_portal" ]] && ! _portal_enabled; then
    ui_warn "Phase ${DEPLOY_PHASE} finished with no portal/Caddy install (DEPLOYMENT_PORTAL_ENABLED is off)."
  else
    ui_done "Phase ${DEPLOY_PHASE} completed successfully"
  fi
fi
