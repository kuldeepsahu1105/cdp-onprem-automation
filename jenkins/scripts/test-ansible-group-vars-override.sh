#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
RENDERER="$REPO_ROOT/jenkins/scripts/render-ansible-group-vars-override.py"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat >"$TMP_DIR/input.yml" <<'YAML'
arbitrary_future_variable: accepted
cm_repo_username: from-yaml
nested_override:
  retries: 7
  enabled: true
cm_version: "7.13.4"
cm_repo_version_path: "patch/7.13.4"
cdh_version: "7.3.4"
YAML

ANSIBLE_GROUP_VARS_FILE="$TMP_DIR/input.yml" \
  python3 "$RENDERER" "$TMP_DIR/output.yml" >/dev/null

python3 - "$TMP_DIR/output.yml" <<'PY'
import sys
import yaml

with open(sys.argv[1], encoding="utf-8") as stream:
    values = yaml.safe_load(stream)

assert values["arbitrary_future_variable"] == "accepted"
assert values["cm_repo_username"] == "from-yaml"
assert values["nested_override"] == {"retries": 7, "enabled": True}
assert values["cm_version"] == "7.13.4.0"
assert values["cm_repo_version_path"] == "7.13.4.0"
assert values["cdh_version"] == "7.3.4.0"
PY

# Explicit cumulative patch paths with a four-part build remain unchanged.
cat >"$TMP_DIR/patch.yml" <<'YAML'
cm_version: "7.13.2.6"
cm_repo_version_path: "patch/7.13.2.6"
YAML

ANSIBLE_GROUP_VARS_FILE="$TMP_DIR/patch.yml" \
  python3 "$RENDERER" "$TMP_DIR/patch-output.yml" >/dev/null

python3 - "$TMP_DIR/patch-output.yml" <<'PY'
import sys
import yaml

with open(sys.argv[1], encoding="utf-8") as stream:
    values = yaml.safe_load(stream)

assert values["cm_version"] == "7.13.2.6"
assert values["cm_repo_version_path"] == "patch/7.13.2.6"
PY

# High-build historical releases use the direct archive directory.
cat >"$TMP_DIR/high-build.yml" <<'YAML'
cm_version: "7.13.2.20000"
cm_repo_version_path: "7.13.2.20000"
YAML

ANSIBLE_GROUP_VARS_FILE="$TMP_DIR/high-build.yml" \
  python3 "$RENDERER" "$TMP_DIR/high-build-output.yml" >/dev/null

python3 - "$TMP_DIR/high-build-output.yml" <<'PY'
import sys
import yaml

with open(sys.argv[1], encoding="utf-8") as stream:
    values = yaml.safe_load(stream)

assert values["cm_version"] == "7.13.2.20000"
assert values["cm_repo_version_path"] == "7.13.2.20000"
PY

# Textarea keys survive merge; Jenkins controller safety defaults override reachability keys.
ANSIBLE_GROUP_VARS_FILE="$TMP_DIR/input.yml" \
  ANSIBLE_CONTROL_VIA_JENKINS=1 \
  BUILD_NUMBER=1 \
  python3 "$RENDERER" "$TMP_DIR/jenkins.yml" >/dev/null

python3 - "$TMP_DIR/jenkins.yml" <<'PY'
import sys
import yaml

with open(sys.argv[1], encoding="utf-8") as stream:
    values = yaml.safe_load(stream)

assert values["arbitrary_future_variable"] == "accepted"
assert values["ansible_control_reachability"] == "public"
assert values["cm_api_verify_mode"] == "warn"
PY

printf '%s\n' '- invalid' '- top-level-list' >"$TMP_DIR/invalid.yml"
if ANSIBLE_GROUP_VARS_FILE="$TMP_DIR/invalid.yml" \
  python3 "$RENDERER" --validate-only /dev/null >/dev/null 2>&1; then
  echo "FAIL: non-mapping YAML was accepted" >&2
  exit 1
fi

echo "OK: unrestricted Ansible group_vars overrides"
