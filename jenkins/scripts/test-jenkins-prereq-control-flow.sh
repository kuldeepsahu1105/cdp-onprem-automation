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
assert "params.SG_MODE?.trim() ?: 'CREATE_NEW'" in jenkinsfile
assert 'local sg_mode="${SG_MODE:-CREATE_NEW}"' in defaults
PY

echo "OK: prerequisite validation continues after sourced Ansible check and defaults to SG creation"
