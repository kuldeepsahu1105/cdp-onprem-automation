#!/usr/bin/env bash
set -euo pipefail

cm_lib_dir="${CM_LIB_DIR:-/opt/cloudera/cm/lib}"
cm_cdh7_dir="${CM_CDH7_DIR:-${cm_lib_dir}/cdh7}"
runtime_parcel_jars_dir="${CM_RUNTIME_PARCEL_JARS_DIR:-/opt/cloudera/parcels/CDH/jars}"
disabled_suffix="${CM_HIVE_PARENT_DISABLED_SUFFIX:-.disabled-ansible-hive-canary-parent}"
package_name="${CM_DAEMONS_PACKAGE_NAME:-cloudera-manager-daemons}"
rpm_bin="${RPM_BIN:-rpm}"
unzip_bin="${UNZIP_BIN:-unzip}"
changed=0

die() {
  echo "ERROR: $*" >&2
  exit 1
}

command -v "${rpm_bin}" >/dev/null 2>&1 \
  || die "Required RPM ownership tool is unavailable: ${rpm_bin}"
command -v "${unzip_bin}" >/dev/null 2>&1 \
  || die "Required jar inspection tool is unavailable: ${unzip_bin}"

jar_has_class() {
  local jar_file="$1"
  local wanted="$2"
  "${unzip_bin}" -Z1 "${jar_file}" 2>/dev/null \
    | grep -Fx "${wanted}" >/dev/null
}

package_owner() {
  "${rpm_bin}" -qf --qf '%{NAME}' "$1" 2>/dev/null || true
}

disabled_original_path() {
  local disabled="$1"
  case "${disabled}" in
    *.jar"${disabled_suffix}")
      printf '%s\n' "${disabled%${disabled_suffix}}"
      ;;
    *.jar.disabled-*parent)
      printf '%s\n' "${disabled%%.disabled-*parent}"
      ;;
    *)
      return 1
      ;;
  esac
}

providers_equivalent() {
  local active="$1"
  local disabled="$2"
  if test -L "${active}" && test -L "${disabled}"; then
    test "$(readlink -f "${active}")" = "$(readlink -f "${disabled}")"
  elif test -f "${active}" && test -f "${disabled}"; then
    cmp -s "${active}" "${disabled}"
  else
    return 1
  fi
}

append_unique() {
  local value="$1"
  shift
  local existing
  for existing in "$@"; do
    test "${existing}" = "${value}" && return 1
  done
  return 0
}

disable_provider() {
  local wanted="$1"
  local jar_file disabled original_path owner matching_disabled
  local runtime_provider_count=0
  local runtime_hive_client_bridge_count=0
  local -a active_providers=()
  local -a disabled_providers=()
  local -a runtime_provider_roots=()

  test -d "${cm_cdh7_dir}" && runtime_provider_roots+=("${cm_cdh7_dir}")
  test -d "${runtime_parcel_jars_dir}" \
    && runtime_provider_roots+=("${runtime_parcel_jars_dir}")

  shopt -s nullglob
  local runtime_root
  for runtime_root in "${runtime_provider_roots[@]}"; do
    for jar_file in "${runtime_root}"/*hive*.jar "${runtime_root}"/*Hive*.jar; do
      jar_has_class "${jar_file}" "${wanted}" || continue
      runtime_provider_count=$((runtime_provider_count + 1))
      echo "runtime_provider=${jar_file} class=${wanted}"
    done
  done

  for jar_file in "${cm_cdh7_dir}"/cdh7-hive-client-*-shaded.jar; do
    test -f "${jar_file}" || continue
    runtime_hive_client_bridge_count=$((runtime_hive_client_bridge_count + 1))
    echo "runtime_hive_client_bridge=${jar_file}"
  done

  for disabled in \
    "${cm_lib_dir}"/*.jar"${disabled_suffix}" \
    "${cm_lib_dir}"/*.jar.disabled-*parent
  do
    test -f "${disabled}" || test -L "${disabled}" || continue
    jar_has_class "${disabled}" "${wanted}" || continue
    append_unique "${disabled}" "${disabled_providers[@]}" \
      && disabled_providers+=("${disabled}")
  done

  for jar_file in "${cm_lib_dir}"/*.jar; do
    test -f "${jar_file}" || test -L "${jar_file}" || continue
    jar_has_class "${jar_file}" "${wanted}" || continue
    active_providers+=("${jar_file}")
  done

  if test "${#active_providers[@]}" -eq 0 \
    && test "${#disabled_providers[@]}" -eq 0; then
    echo "no_conflicting_top_level_provider=${wanted}"
    return 0
  fi

  if test "${runtime_provider_count}" -eq 0 \
    && test "${runtime_hive_client_bridge_count}" -eq 0; then
    die "Runtime Hive provider and CM Hive client bridge are missing for ${wanted}"
  fi

  for disabled in "${disabled_providers[@]}"; do
    original_path="$(disabled_original_path "${disabled}")" \
      || die "Unexpected disabled provider name ${disabled}"
    owner="$(package_owner "${original_path}")"
    test "${owner}" = "${package_name}" \
      || die "Disabled provider is not owned by ${package_name}: ${disabled}"
    echo "existing_disabled_provider=${disabled} package=${owner}"
  done

  for jar_file in "${active_providers[@]}"; do
    owner="$(package_owner "${jar_file}")"
    test "${owner}" = "${package_name}" \
      || die "Hive provider is not owned by ${package_name}: ${jar_file}"

    matching_disabled=""
    for disabled in "${disabled_providers[@]}"; do
      providers_equivalent "${jar_file}" "${disabled}" || continue
      matching_disabled="${disabled}"
      break
    done

    if test -n "${matching_disabled}"; then
      rm "${jar_file}"
      echo "removed_restored_provider=${jar_file} duplicate_of=${matching_disabled}"
      changed=1
      continue
    fi

    disabled="${jar_file}${disabled_suffix}"
    if test -e "${disabled}" || test -L "${disabled}"; then
      die "Refusing to overwrite existing disabled provider ${disabled}"
    fi

    mv "${jar_file}" "${disabled}"
    echo "disabled_provider=${jar_file} package=${owner}"
    disabled_providers+=("${disabled}")
    changed=1
  done
}

disable_provider org/apache/hadoop/hive/conf/HiveConf.class
disable_provider org/apache/hadoop/hive/metastore/HiveMetaStoreClient.class

if test "${changed}" -eq 1; then
  echo "repair_changed=true"
else
  echo "repair_changed=false"
fi
