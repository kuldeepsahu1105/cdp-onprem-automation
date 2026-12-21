#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "$repo_root" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
regenerate = (
    root / "jenkins/scripts/regenerate-inventory-from-terraform.sh"
).read_text()
preflight = (
    root / "jenkins/scripts/ansible-connectivity-preflight.sh"
).read_text()
validate = (root / "jenkins/scripts/validate-prereqs.sh").read_text()

for content in (regenerate, preflight, validate):
    assert "ansible_host=" in content

assert "count + 0" in regenerate
assert "count + 0" in validate
assert "produced an empty inventory" in regenerate
assert "Select the TERRAFORM stage for a fresh install" in regenerate
assert 'if [[ "$checked" -eq 0 ]]' in preflight
assert "inventory contains no hosts with ansible_host" in preflight
assert "inventory.ini contains no hosts with ansible_host" in validate

print("Non-empty Ansible inventory checks passed")
PY

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
mkdir -p "$tmp_dir/bin" "$tmp_dir/tf"

cat >"$tmp_dir/bin/terraform" <<'EOF'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "workspace list") printf '* test\n' ;;
  "workspace select") exit 0 ;;
  "output -json") printf '{}\n' ;;
  *) exit 0 ;;
esac
EOF
chmod +x "$tmp_dir/bin/terraform"

cat >"$tmp_dir/generate.sh" <<'EOF'
#!/usr/bin/env bash
cat >ansible_inventory.ini <<'INVENTORY'
[cldr-mngr]
# No hosts found for cldr-mngr
INVENTORY
EOF
chmod +x "$tmp_dir/generate.sh"

if PATH="$tmp_dir/bin:$PATH" \
  TF_DIR="$tmp_dir/tf" \
  GEN_SCRIPT="$tmp_dir/generate.sh" \
  DEST_INVENTORY="$tmp_dir/inventory.ini" \
  ENVIRONMENT=test \
  "$repo_root/jenkins/scripts/regenerate-inventory-from-terraform.sh" \
  >"$tmp_dir/regenerate.log" 2>&1; then
  cat "$tmp_dir/regenerate.log"
  echo "Expected empty Terraform inventory regeneration to fail" >&2
  exit 1
fi

grep -F "produced an empty inventory" "$tmp_dir/regenerate.log" >/dev/null
test ! -e "$tmp_dir/inventory.ini"
echo "Empty Terraform inventory rejection passed"
