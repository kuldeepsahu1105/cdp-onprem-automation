#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
RECONCILE="$REPO_ROOT/scripts/lib/reconcile_cm_servicemonitor_hive_parent_jars.sh"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

make_jar() {
  python3 - "$1" "$2" <<'PY'
from pathlib import Path
import sys
import zipfile

path = Path(sys.argv[1])
entry = sys.argv[2]
path.parent.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(path, "w") as archive:
    archive.writestr(entry, b"fixture")
PY
}

make_empty_jar() {
  python3 - "$1" <<'PY'
from pathlib import Path
import sys
import zipfile

path = Path(sys.argv[1])
path.parent.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(path, "w"):
    pass
PY
}

FAKE_RPM="$TMP_ROOT/rpm"
cat >"$FAKE_RPM" <<'EOF'
#!/usr/bin/env bash
printf 'cloudera-manager-daemons'
EOF
chmod +x "$FAKE_RPM"

run_reconcile() {
  local root="$1"
  CM_LIB_DIR="$root/lib" \
  CM_CDH7_DIR="$root/lib/cdh7" \
  CM_RUNTIME_PARCEL_JARS_DIR="$root/no-active-parcel" \
  RPM_BIN="$FAKE_RPM" \
  bash "$RECONCILE"
}

prepare_layout() {
  local root="$1"
  mkdir -p "$root/lib/cdh7" "$root/common_jars"
  make_empty_jar "$root/lib/cdh7/cdh7-hive-client-7.13.5-shaded.jar"
}

test_regular_files() {
  local root="$TMP_ROOT/regular"
  local output
  prepare_layout "$root"
  make_jar "$root/lib/hive-common.jar" \
    org/apache/hadoop/hive/conf/HiveConf.class
  make_jar "$root/lib/hive-standalone-metastore.jar" \
    org/apache/hadoop/hive/metastore/HiveMetaStoreClient.class

  output="$(run_reconcile "$root")"
  grep -q 'repair_changed=true' <<<"$output"
  test -f "$root/lib/hive-common.jar.disabled-ansible-hive-canary-parent"
  test -f "$root/lib/hive-standalone-metastore.jar.disabled-ansible-hive-canary-parent"

  output="$(run_reconcile "$root")"
  grep -q 'repair_changed=false' <<<"$output"

  cp "$root/lib/hive-common.jar.disabled-ansible-hive-canary-parent" \
    "$root/lib/hive-common.jar"
  cp "$root/lib/hive-standalone-metastore.jar.disabled-ansible-hive-canary-parent" \
    "$root/lib/hive-standalone-metastore.jar"
  output="$(run_reconcile "$root")"
  grep -q 'removed_restored_provider=' <<<"$output"
  grep -q 'repair_changed=true' <<<"$output"
  test ! -e "$root/lib/hive-common.jar"
  test ! -e "$root/lib/hive-standalone-metastore.jar"
}

test_symlinks() {
  local root="$TMP_ROOT/symlink"
  local output
  prepare_layout "$root"
  make_jar "$root/common_jars/hive-common.jar" \
    org/apache/hadoop/hive/conf/HiveConf.class
  make_jar "$root/common_jars/hive-standalone-metastore.jar" \
    org/apache/hadoop/hive/metastore/HiveMetaStoreClient.class
  ln -s ../common_jars/hive-common.jar "$root/lib/hive-common.jar"
  ln -s ../common_jars/hive-standalone-metastore.jar \
    "$root/lib/hive-standalone-metastore.jar"

  output="$(run_reconcile "$root")"
  grep -q 'repair_changed=true' <<<"$output"
  test -L "$root/lib/hive-common.jar.disabled-ansible-hive-canary-parent"
  test -L "$root/lib/hive-standalone-metastore.jar.disabled-ansible-hive-canary-parent"

  output="$(run_reconcile "$root")"
  grep -q 'repair_changed=false' <<<"$output"

  ln -s ../common_jars/hive-common.jar "$root/lib/hive-common.jar"
  ln -s ../common_jars/hive-standalone-metastore.jar \
    "$root/lib/hive-standalone-metastore.jar"
  output="$(run_reconcile "$root")"
  grep -q 'removed_restored_provider=' <<<"$output"
  grep -q 'repair_changed=true' <<<"$output"
  test ! -e "$root/lib/hive-common.jar"
  test ! -e "$root/lib/hive-standalone-metastore.jar"
}

test_missing_unzip_fails_closed() {
  local root="$TMP_ROOT/missing-unzip"
  local output
  prepare_layout "$root"
  make_jar "$root/lib/hive-common.jar" \
    org/apache/hadoop/hive/conf/HiveConf.class

  if output="$(
    CM_LIB_DIR="$root/lib" \
    CM_CDH7_DIR="$root/lib/cdh7" \
    CM_RUNTIME_PARCEL_JARS_DIR="$root/no-active-parcel" \
    RPM_BIN="$FAKE_RPM" \
    UNZIP_BIN="$root/missing-unzip" \
    bash "$RECONCILE" 2>&1
  )"; then
    echo "Expected reconciliation to fail when unzip is unavailable" >&2
    exit 1
  fi
  grep -q 'Required jar inspection tool is unavailable' <<<"$output"
  test -f "$root/lib/hive-common.jar"
}

test_regular_files
test_symlinks
test_missing_unzip_fails_closed

echo "OK: CM Hive parent reconciliation is safe and idempotent"
