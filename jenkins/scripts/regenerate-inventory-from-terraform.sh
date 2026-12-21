#!/usr/bin/env bash
# Regenerate ansible-playbooks/inventory.ini from Terraform outputs (public ansible_host).
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
TF_DIR="${TF_DIR:-$REPO_ROOT/terraform-code/cloudera-pvc-terraform}"
GEN_SCRIPT="${GEN_SCRIPT:-$REPO_ROOT/generate_inventory.sh}"
DEST_INVENTORY="${DEST_INVENTORY:-$REPO_ROOT/ansible-playbooks/inventory.ini}"
ENVIRONMENT="${ENVIRONMENT:-development}"

log() { printf '[inventory] %s\n' "$*"; }

if [[ ! -d "$TF_DIR" ]]; then
  log "SKIP: Terraform directory not found: $TF_DIR"
  exit 0
fi

if [[ ! -f "$GEN_SCRIPT" ]]; then
  log "ERROR: generate_inventory.sh not found at $GEN_SCRIPT"
  exit 1
fi

if ! command -v terraform >/dev/null 2>&1; then
  log "ERROR: terraform not in PATH"
  exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
  log "ERROR: jq not in PATH"
  exit 1
fi

cd "$TF_DIR"
if terraform workspace list 2>/dev/null | grep -qw "$ENVIRONMENT"; then
  terraform workspace select "$ENVIRONMENT" >/dev/null
  log "Terraform workspace: $ENVIRONMENT"
fi

if ! terraform output -json >/dev/null 2>&1; then
  log "SKIP: no Terraform outputs (run Terraform apply first)"
  exit 0
fi

bash "$GEN_SCRIPT"
if [[ ! -f "$TF_DIR/ansible_inventory.ini" ]]; then
  log "ERROR: $TF_DIR/ansible_inventory.ini was not generated"
  exit 1
fi

generated_host_count="$(
  awk '
    /^[^#[:space:]]/ {
      for (i=2; i<=NF; i++) {
        if ($i ~ /^ansible_host=/) count++
      }
    }
    END { print count + 0 }
  ' "$TF_DIR/ansible_inventory.ini"
)"
if [[ "$generated_host_count" -eq 0 ]]; then
  log "ERROR: Terraform workspace '$ENVIRONMENT' produced an empty inventory."
  log "Select the TERRAFORM stage for a fresh install, or provide Terraform state/outputs containing instances before running Ansible."
  exit 1
fi

mkdir -p "$(dirname "$DEST_INVENTORY")"
cp -f "$TF_DIR/ansible_inventory.ini" "$DEST_INVENTORY"
log "Wrote $DEST_INVENTORY with $generated_host_count host(s) (ansible_host = public IPs from Terraform)"
