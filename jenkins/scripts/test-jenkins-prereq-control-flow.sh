#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

output="$(
  REPO_ROOT="$REPO_ROOT" \
  LOG_DIR="$tmp_dir" \
  bash -c '
    set -euo pipefail
    source "$REPO_ROOT/jenkins/scripts/ensure-ansible.sh"
    printf "VALIDATION_CONTINUED\n"
  '
)"
grep -q '^VALIDATION_CONTINUED$' <<<"$output"

python3 - "$REPO_ROOT/Jenkinsfile" "$REPO_ROOT/scripts/lib/jenkins_pipeline_defaults.sh" <<'PY'
from pathlib import Path
import sys

jenkinsfile = Path(sys.argv[1]).read_text()
defaults = Path(sys.argv[2]).read_text()

assert "choices: ['CREATE_NEW', 'USE_EXISTING']" in jenkinsfile
assert "params.SG_MODE?.toString()?.trim() ?: 'CREATE_NEW'" in jenkinsfile
assert "disableConcurrentBuilds(abortPrevious: false)" in jenkinsfile
assert 'local sg_mode="${SG_MODE:-CREATE_NEW}"' in defaults
assert "'EXISTING_SG_NAME'," in jenkinsfile
assert "'required when SG_MODE=USE_EXISTING'" in jenkinsfile
assert "'ALLOWED_CIDRS must contain at least one source CIDR when '" in jenkinsfile
assert "'VPC_AZS must contain at least one availability zone when VPC_MODE=CREATE_NEW.'" in jenkinsfile
assert "'VPC_PUBLIC_SUBNETS_CIDR must contain at least one subnet when VPC_MODE=CREATE_NEW.'" in jenkinsfile
assert "'VPC_PRIVATE_SUBNETS_CIDR must contain at least one subnet when '" in jenkinsfile
assert "if (stages.contains('ECS_DATA_SERVICES')) {" in jenkinsfile
assert "'ECS_DATA_SERVICES_DEPLOY_ENABLED=true requires at least one of '" in jenkinsfile
assert "'INFO: Ignoring ECS Data Services deployment parameters because ECS_DATA_SERVICES is not selected.'" in jenkinsfile
assert "'ECS_DATA_SERVICES_DEPLOY_ENABLED=true requires the ECS_DATA_SERVICES pipeline stage.'" not in jenkinsfile
assert "persist_terraform_state_from_workspace terraform-code/cloudera-pvc-terraform" in jenkinsfile
PY

echo "OK: prerequisite flow continues and mode-dependent Jenkins parameters are validated early"
