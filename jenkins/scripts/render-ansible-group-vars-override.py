#!/usr/bin/env python3
"""Build ansible-playbooks/jenkins_override.yml from Jenkins/CLI inputs (applied via -e @file)."""

from __future__ import annotations

import base64
import os
import re
import sys
from pathlib import Path

try:
    import yaml
except ImportError:
    print("ERROR: python3 PyYAML required (pip install pyyaml)", file=sys.stderr)
    sys.exit(1)

REPO_ROOT = Path(__file__).resolve().parents[2]

# Jenkins env vars only (not accepted from ANSIBLE_GROUP_VARS_YAML textarea).
ENV_TO_VAR = [
    ("CM_REPO_USERNAME", "cm_repo_username"),
    ("CM_REPO_PASSWORD", "cm_repo_password"),
    ("AD_JOIN_USER", "ad_join_user"),
    ("AD_JOIN_PASSWORD", "ad_join_password"),
    ("AD_KDC_ADMIN_USER", "ad_kdc_admin_user"),
    ("AD_KDC_ADMIN_PASSWORD", "ad_kdc_admin_password"),
    ("AD_LDAP_BIND_DN", "ad_ldap_bind_dn"),
    ("AD_LDAP_BIND_PASSWORD", "ad_ldap_bind_password"),
    # Terraform/Jenkins tfvars (see scripts/lib/parse_tfvars_yaml.py owner→OWNER, environment→ENVIRONMENT)
    ("OWNER", "deployment_owner"),
    ("ENVIRONMENT", "deployment_name_prefix"),
]

# Jenkins booleanParam values (applied after textarea; override all.yml and textarea).
BOOL_ENV_TO_VAR = [
    ("MONITORING_STACK_ENABLED", "monitoring_stack_enabled"),
    ("CM_API_PREFER_PRIVATE_IP", "cm_api_prefer_private_ip"),
    ("ANSIBLE_CONTROLLER_OUTSIDE_VPC", "ansible_controller_outside_vpc"),
    ("DEPLOYMENT_PORTAL_URL_VERIFY_SKIP_VPC", "deployment_portal_url_verify_skip_vpc"),
]

_RFC1918_HOST = re.compile(
    r"^(?:10\.|192\.168\.|172\.(?:1[6-9]|2[0-9]|3[0-1])\.)"
)


def _running_on_jenkins() -> bool:
    return bool(os.environ.get("BUILD_NUMBER") or os.environ.get("JENKINS_URL"))


def _inventory_first_public_ip(group: str, inventory_path: Path) -> str:
    if not inventory_path.is_file():
        return ""
    in_group = False
    for raw in inventory_path.read_text(encoding="utf-8").splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        if line.startswith("[") and line.endswith("]"):
            in_group = line[1:-1].strip() == group
            continue
        if not in_group:
            continue
        values: dict[str, str] = {}
        for token in line.split():
            if "=" in token:
                key, value = token.split("=", 1)
                values[key] = value.strip().strip("'\"")
        for key in ("public_ip", "ansible_host"):
            host = values.get(key, "")
            if host and not _RFC1918_HOST.match(host):
                return host
        break
    return ""


def _normalize_deployment_portal_http_port(overrides: dict) -> None:
    """Legacy labs used Caddy on :8088; repo default is :81 (group_vars/all.yml)."""
    port = overrides.get("deployment_portal_http_port")
    if port in (8088, "8088"):
        print(
            "[ansible-vars] WARN: deployment_portal_http_port 8088 is deprecated; using 81 "
            "(remove 8088 from ANSIBLE_GROUP_VARS_YAML)",
            file=sys.stderr,
        )
        overrides["deployment_portal_http_port"] = 81


def _normalize_cm_release_overrides(overrides: dict) -> None:
    """Migrate the obsolete inferred patch path for ordinary four-part releases."""
    raw_version = str(overrides.get("cm_version", "")).strip()
    if not raw_version:
        return

    version_parts = raw_version.split(".")
    normalized_version = (
        f"{raw_version}.0" if len(version_parts) == 3 else raw_version
    )
    if normalized_version != raw_version:
        print(
            f"[ansible-vars] WARN: cm_version {raw_version} normalized to "
            f"{normalized_version}",
            file=sys.stderr,
        )
        overrides["cm_version"] = normalized_version

    repo_path = str(overrides.get("cm_repo_version_path", "")).strip()
    legacy_patch_paths = set()
    if normalized_version.endswith(".0"):
        legacy_patch_paths.add(f"patch/{normalized_version[:-2]}")
        if len(version_parts) == 3:
            legacy_patch_paths.add(f"patch/{raw_version}")
    if repo_path in legacy_patch_paths:
        print(
            f"[ansible-vars] WARN: obsolete cm_repo_version_path {repo_path} "
            f"normalized to {normalized_version}",
            file=sys.stderr,
        )
        overrides["cm_repo_version_path"] = normalized_version


def _normalize_cdh_release_overrides(overrides: dict) -> None:
    """Canonicalize three-part CDH releases to their published build."""
    raw_version = str(overrides.get("cdh_version", "")).strip()
    if raw_version and len(raw_version.split(".")) == 3:
        normalized_version = (
            "7.3.4.1" if raw_version == "7.3.4" else f"{raw_version}.0"
        )
        print(
            f"[ansible-vars] WARN: cdh_version {raw_version} normalized to "
            f"{normalized_version}",
            file=sys.stderr,
        )
        overrides["cdh_version"] = normalized_version


def _jenkins_controller_defaults() -> dict:
    """Ansible from Jenkins cannot reach VPC RFC1918 addresses — use public IPs / delegate probes."""
    if not _running_on_jenkins():
        return {}
    defaults: dict = {
        "ansible_control_reachability": "public",
        "ansible_controller_outside_vpc": True,
        "cm_api_prefer_private_ip": False,
        "deployment_portal_url_verify_skip_vpc": True,
        "deployment_external_url_verify": "warn",
        "deployment_portal_external_url_verify": "warn",
        "deployment_ipa_direct_fqdn_external_url_verify": "skip",
        "cm_api_verify_mode": "warn",
        # Caddy edge on ops (ipaserver) for portal/pgAdmin/monitoring/IPA — not 8088. CM API uses :7180/:7183.
        "deployment_portal_http_port": 81,
    }
    inv = REPO_ROOT / "ansible-playbooks" / "inventory.ini"
    cm_public = _inventory_first_public_ip("cldr-mngr", inv)
    if cm_public:
        defaults["cm_api_connect_host"] = cm_public
    return defaults


def _load_yaml_fragment() -> dict:
    raw = os.environ.get("ANSIBLE_GROUP_VARS_YAML", "").strip()
    b64 = os.environ.get("ANSIBLE_GROUP_VARS_YAML_B64", "").strip()
    if b64:
        raw = base64.b64decode(b64).decode("utf-8", errors="replace").strip()
    path = os.environ.get("ANSIBLE_GROUP_VARS_FILE", "").strip()
    if path and Path(path).is_file():
        raw = Path(path).read_text(encoding="utf-8")
    if not raw:
        return {}
    data = yaml.safe_load(raw)
    if data is None:
        return {}
    if not isinstance(data, dict):
        print("ERROR: ANSIBLE_GROUP_VARS_YAML must be a YAML mapping (key: value)", file=sys.stderr)
        sys.exit(1)
    return data


def _coerce_bool_strings(data: dict) -> dict:
    out = {}
    for key, val in data.items():
        if isinstance(val, str):
            low = val.lower()
            if low in ("true", "yes", "on"):
                out[key] = True
                continue
            if low in ("false", "no", "off"):
                out[key] = False
                continue
        out[key] = val
    return out


def main() -> int:
    validate_only = False
    args = sys.argv[1:]
    if args and args[0] == "--validate-only":
        validate_only = True
        args = args[1:]

    if len(args) != 1:
        print(
            f"Usage: {sys.argv[0]} [--validate-only] <output-jenkins_override.yml>",
            file=sys.stderr,
        )
        return 2

    out_path = Path(args[0])
    textarea = _load_yaml_fragment()
    overrides: dict = _coerce_bool_strings(textarea)

    for env_key, var_name in ENV_TO_VAR:
        val = os.environ.get(env_key, "").strip()
        if val:
            overrides[var_name] = val

    for env_key, var_name in BOOL_ENV_TO_VAR:
        if env_key not in os.environ:
            continue
        raw = os.environ.get(env_key, "").strip().lower()
        if raw in ("", "auto"):
            continue
        overrides[var_name] = raw in ("true", "1", "yes", "on")

    _normalize_deployment_portal_http_port(overrides)
    _normalize_cm_release_overrides(overrides)
    _normalize_cdh_release_overrides(overrides)

    # Jenkins controller safety defaults win over ANSIBLE_GROUP_VARS_YAML (e.g. cm_api_verify_mode: warn).
    overrides.update(_jenkins_controller_defaults())

    if validate_only:
        print(f"[ansible-vars] YAML override keys OK ({len(textarea)} from textarea)")
        return 0

    if not overrides:
        if out_path.is_file():
            out_path.unlink()
        print("[ansible-vars] No overrides — using group_vars/all.yml only")
        return 0

    out_path.parent.mkdir(parents=True, exist_ok=True)
    header = (
        "# Generated at runtime — do not commit.\n"
        "# Applied via ansible -e @file (extra vars — wins over group_vars/all.yml and\n"
        "# playbook include_vars from config.yml).\n"
    )
    out_path.write_text(
        header + yaml.safe_dump(overrides, default_flow_style=False, sort_keys=False),
        encoding="utf-8",
    )

    print(f"[ansible-vars] Wrote {len(overrides)} override(s) to {out_path}")
    for key in sorted(overrides):
        if "password" in key.lower() or key.endswith("_pass"):
            print(f"[ansible-vars]   {key}=***")
        else:
            print(f"[ansible-vars]   {key}={overrides[key]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
