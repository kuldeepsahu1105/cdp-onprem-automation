#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

fixture_root="$tmp_dir/repo"
mkdir -p "$fixture_root/ansible-playbooks/group_vars"
printf 'ansible_user: ec2-user\n' > "$fixture_root/ansible-playbooks/group_vars/all.yml"

cat > "$tmp_dir/inventory.ini" <<'EOF'
[ipaserver]
ipa-node ansible_host=13.212.4.55 private_ip=172.31.68.233

[cldr-mngr]
cm-node ansible_host=52.76.86.2 private_ip=172.31.77.25

[ecs-masters]
ecs-node ansible_host=54.169.224.96 private_ip=172.31.79.41
EOF

build_access_info() {
  REPO_ROOT="$fixture_root" \
  OUT_DIR="$tmp_dir" \
  INVENTORY="$tmp_dir/inventory.ini" \
  ENVIRONMENT="test" \
  JOB_NAME="test-build" \
  BUILD_NUMBER="1" \
  ANSIBLE_PHASES="" \
  PIPELINE_STAGES="" \
    "$repo_root/jenkins/scripts/build-cm-access-info.sh" >/dev/null
}

build_access_info
output="$(cat "$tmp_dir/cm-access.txt")"

grep -Fq \
  "Example (CM host): ssh -i ./your-key.pem -l ec2-user 52.76.86.2" \
  <<<"$output"
grep -Fq "Replace ./your-key.pem" <<<"$output"
grep -Fq "Key permissions: chmod 600 ./your-key.pem" <<<"$output"
grep -Fq "http://52.76.86.2:7180/" <<<"$output"

if grep -Fq " -l ec2-user 13.212.4.55" <<<"$output"; then
  echo "CM SSH example incorrectly used the ipaserver address" >&2
  exit 1
fi

touch "$tmp_dir/deployment key.pem" "$tmp_dir/cm-ipa-ca-bundle.pem"
build_access_info
output="$(cat "$tmp_dir/cm-access.txt")"
grep -Fq 'Key permissions: chmod 600 ./deployment\ key.pem' <<<"$output"
grep -Fq 'ssh -i ./deployment\ key.pem -l ec2-user 52.76.86.2' <<<"$output"
grep -Fq 'Save the attached deployment key.pem in your current directory.' <<<"$output"

touch "$tmp_dir/sshkey.pem"
build_access_info
output="$(cat "$tmp_dir/cm-access.txt")"
grep -Fq 'ssh -i ./sshkey.pem -l ec2-user 52.76.86.2' <<<"$output"
if grep -Eq '<pem-file>|ec2-user@|ssh -i .*cm-ipa-ca-bundle' <<<"$output"; then
  echo "SSH commands contain a placeholder, mail link target, or CA bundle" >&2
  exit 1
fi

python3 - "$repo_root/Jenkinsfile" <<'PY'
import ast
import html
from pathlib import Path
import re
import sys

pipeline = Path(sys.argv[1]).read_text()
summary = pipeline.split("def summaryText = ", 1)[1].split("def stageInfo", 1)[0]
sample = "Key permissions: chmod 600 <pem-file>\nSSH & Cloudera Manager"
rendered = sample
for old, new in re.findall(r"\.replace\(('.*?'), ('.*?')\)", summary):
    rendered = rendered.replace(ast.literal_eval(old), ast.literal_eval(new))
assert "&lt;pem-file&gt;" in rendered
assert "<pem-file>" not in rendered
assert html.unescape(rendered.replace("<br/>", "\n")) == sample
PY

echo "CM access SSH command and inventory group selection checks passed"
