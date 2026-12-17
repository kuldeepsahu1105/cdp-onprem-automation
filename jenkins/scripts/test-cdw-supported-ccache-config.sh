#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "$repo_root" <<'PY'
from pathlib import Path
from http.cookiejar import CookieJar
from http.server import BaseHTTPRequestHandler, HTTPServer
from importlib.util import module_from_spec, spec_from_file_location
from email.message import Message
import json
import re
import subprocess
import sys
import threading
import types
import yaml

root = Path(sys.argv[1])
followup_path = (
    root / "ansible-playbooks/roles/ecs/tasks/ecs_data_service_cdw_followup.yml"
)
followup = followup_path.read_text()
followup_tasks = yaml.safe_load(followup)
vw_tasks_path = (
    root
    / "ansible-playbooks/roles/ecs/tasks/ecs_data_service_cdw_virtual_warehouse.yml"
)
vw_tasks = vw_tasks_path.read_text()
vw_task_list = yaml.safe_load(vw_tasks)
dwx_module = (
    root / "ansible-playbooks/library/cdw_private_dwx.py"
).read_text()
compatibility = (
    root / "ansible-playbooks/common_tasks/ecs_data_service_cdw_followup.yml"
).read_text()
group_vars = yaml.safe_load(
    (root / "ansible-playbooks/group_vars/all.yml").read_text()
)

ansible_module = types.ModuleType("ansible")
ansible_module_utils = types.ModuleType("ansible.module_utils")
ansible_basic = types.ModuleType("ansible.module_utils.basic")
ansible_basic.AnsibleModule = object
sys.modules["ansible"] = ansible_module
sys.modules["ansible.module_utils"] = ansible_module_utils
sys.modules["ansible.module_utils.basic"] = ansible_basic
dwx_spec = spec_from_file_location(
    "cdw_private_dwx",
    root / "ansible-playbooks/library/cdw_private_dwx.py",
)
dwx_runtime = module_from_spec(dwx_spec)
dwx_spec.loader.exec_module(dwx_runtime)


def require(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


require(
    dwx_runtime.build_operation_url(
        "https://console.example",
        "create_hive_virtual_warehouse",
        cluster_id="cluster/id",
    )
    == "https://console.example/dwx/api/v2/environments/cluster%2Fid/llaps?start",
    "Hive DWX operation URL must use the URL-encoded CDW cluster ID",
)
require(
    dwx_runtime.parse_existing_cluster_id(
        500,
        {
            "message": (
                "environment is already activated "
                "(existing clusterId: env-cldr)"
            )
        },
    )
    == "env-cldr",
    "exact already-activated responses must expose the existing cluster ID",
)
require(
    dwx_runtime.parse_existing_cluster_id(
        500,
        {"message": "unrelated internal server error"},
    )
    == "",
    "arbitrary HTTP 500 responses must not be adopted",
)


def decode_serialized_stdout(value):
    payload = json.loads(json.dumps(value))
    if isinstance(payload, str):
        payload = json.loads(payload)
    return payload


def walk(items):
    for item in items:
        yield item
        for key in ("block", "rescue", "always"):
            nested = item.get(key, [])
            if isinstance(nested, list):
                yield from walk(nested)


class LoginBootstrapHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(302)
        self.send_header(
            "Location",
            "/authenticate-ui/challenge.html?accountId=discovered-account",
        )
        self.send_header("Set-Cookie", "bootstrap-cookie=present; Path=/")
        self.end_headers()

    def log_message(self, _format, *_args):
        pass


bootstrap_server = HTTPServer(("127.0.0.1", 0), LoginBootstrapHandler)
bootstrap_thread = threading.Thread(target=bootstrap_server.serve_forever)
bootstrap_thread.start()
try:
    bootstrap_jar = CookieJar()
    bootstrap_opener = dwx_runtime.build_opener(
        dwx_runtime.NoRedirectHandler(),
        dwx_runtime.HTTPCookieProcessor(bootstrap_jar),
    )
    bootstrap_status, bootstrap_headers, _ = dwx_runtime.request(
        bootstrap_opener,
        dwx_runtime.Request(
            f"http://127.0.0.1:{bootstrap_server.server_port}/authenticate/login"
        ),
        5,
    )
finally:
    bootstrap_server.shutdown()
    bootstrap_thread.join()
    bootstrap_server.server_close()
require(
    bootstrap_status == 302
    and "accountId=discovered-account" in bootstrap_headers["Location"],
    "private-console bootstrap must preserve the challenge redirect for account discovery",
)
require(
    any(cookie.name == "bootstrap-cookie" for cookie in bootstrap_jar),
    "private-console bootstrap must retain cookies from the redirect response",
)
require(
    dwx_runtime.build_login_body("cldradmin", "secret")
    == b"username=cldradmin&password=secret",
    "private-console callback body must contain only username and password",
)
require(
    dwx_runtime.parse_login_failure(
        b'<script src="/authenticate-ui/version/challenge-bundle.js"></script>'
    )
    == {
        "message": (
            "Private console returned the authentication challenge page "
            "after the local-login callback."
        )
    },
    "challenge-page login failures must be reported without returning HTML",
)
combined_cookie_headers = Message()
combined_cookie_headers.add_header(
    "Set-Cookie",
    (
        "bootstrap-cookie=present; Path=/, "
        "cdp-pvt-session-token=test-token; Path=/; HttpOnly; Priority=High"
    ),
)
combined_cookie_jar = CookieJar()
require(
    dwx_runtime.ensure_session_cookie(
        combined_cookie_jar,
        combined_cookie_headers,
        "https://console-cdp.apps.example.internal",
    )
    and any(
        cookie.name == "cdp-pvt-session-token"
        and cookie.value == "test-token"
        for cookie in combined_cookie_jar
    ),
    "combined or extended Set-Cookie headers must retain the DWX session token",
)


representative_config = {
    "config": {
        "applicationConfigs": {
            "metastore": {
                "configBlocks": [
                    {
                        "id": "env",
                        "content": {
                            "keyValues": {
                                "SERVICE_OPTS": "-javaagent:/opt/jmx.jar"
                            }
                        },
                    }
                ]
            }
        }
    }
}
require(
    decode_serialized_stdout(representative_config) == representative_config,
    "native mapping stdout must survive JSON serialization",
)
require(
    decode_serialized_stdout(json.dumps(representative_config))
    == representative_config,
    "text stdout must survive JSON serialization and one JSON unwrap",
)
require(
    "ansible.builtin.import_role:" in compatibility
    and "name: ecs" in compatibility
    and "tasks_from: ecs_data_service_cdw_followup" in compatibility,
    "common task compatibility entry point must import the authoritative ECS role task",
)

parser_tasks = {
    item["name"]: item["ansible.builtin.command"]["argv"]
    for item in walk(followup_tasks)
    if item.get("name")
    in {
        "Check database catalog FILE credential cache configuration",
        "Verify database catalog namespace health",
    }
}
require(len(parser_tasks) == 2, "expected both registered-stdout parser tasks")
dbc_patch = {
    "applicationConfigs": {
        "metastore": {
            "configBlocks": [
                {
                    "id": "env",
                    "content": {
                        "keyValues": {
                            "KRB5CCNAME": "FILE:/tmp/krb5cc_expected"
                        }
                    },
                }
            ]
        }
    }
}
for name, argv in parser_tasks.items():
    command = ["python3", "-c", argv[2]]
    if len(argv) > 3:
        command.append(json.dumps(dbc_patch))
    malformed = subprocess.run(
        command,
        input="{not-json",
        text=True,
        capture_output=True,
        check=False,
    )
    require(
        malformed.returncode not in (0, 3),
        f"{name} must fail strictly for malformed JSON input",
    )

merge_task = next(
    item
    for item in walk(followup_tasks)
    if item.get("name")
    == "Merge database catalog FILE cache into live metastore configuration"
)
merged = subprocess.run(
    ["python3", "-c", merge_task["ansible.builtin.command"]["argv"][2], json.dumps(dbc_patch)],
    input=json.dumps(representative_config),
    text=True,
    capture_output=True,
    check=True,
)
merged_config = json.loads(merged.stdout)
merged_values = merged_config["applicationConfigs"]["metastore"]["configBlocks"][0][
    "content"
]["keyValues"]
require(
    merged_values["SERVICE_OPTS"] == "-javaagent:/opt/jmx.jar"
    and merged_values["KRB5CCNAME"] == "FILE:/tmp/krb5cc_expected",
    "DBC live-config merge must preserve SERVICE_OPTS while adding KRB5CCNAME",
)
require(
    set(merged_config) == {"applicationConfigs"}
    and set(merged_config["applicationConfigs"]) == {"metastore"}
    and len(
        merged_config["applicationConfigs"]["metastore"]["configBlocks"]
    ) == 1,
    "DBC update must send only the minimal metastore env patch",
)

vw_merge_task = next(
    item
    for item in walk(vw_task_list)
    if item.get("name")
    == "CDW VW | Merge FILE cache into {{ ecs_cdw_vw.type }} applications"
)
vw_check_task = next(
    item
    for item in walk(vw_task_list)
    if item.get("name")
    == "CDW VW | Check {{ ecs_cdw_vw.type }} FILE credential cache"
)
vw_config = {
    "config": {
        "commonConfigs": {"configBlocks": []},
        "applicationConfigs": {
            "hiveserver2": {
                "configBlocks": [
                    {
                        "id": "env",
                        "content": {
                            "keyValues": {
                                "SERVICE_OPTS": "-javaagent:/opt/hs2-jmx.jar"
                            }
                        },
                    }
                ]
            }
        },
    }
}
required_hive_apps = ["hiveserver2", "query-coordinator", "query-executor"]
vw_merged = subprocess.run(
    [
        "python3",
        "-c",
        vw_merge_task["ansible.builtin.command"]["argv"][2],
        "FILE:/tmp/krb5cc_cdw",
        json.dumps(required_hive_apps),
    ],
    input=json.dumps(vw_config),
    text=True,
    capture_output=True,
    check=True,
)
vw_merged_config = json.loads(vw_merged.stdout)
require(
    set(vw_merged_config["applicationConfigs"]) == set(required_hive_apps),
    "VW updates must exclude unrelated or immutable application configuration",
)
require(
    vw_merged_config["applicationConfigs"]["hiveserver2"]["configBlocks"][0][
        "content"
    ]["keyValues"]["SERVICE_OPTS"]
    == "-javaagent:/opt/hs2-jmx.jar",
    "VW live-config merge must preserve existing application environment values",
)
require(
    all(
        vw_merged_config["applicationConfigs"][name]["configBlocks"][0]["content"][
            "keyValues"
        ]["KRB5CCNAME"]
        == "FILE:/tmp/krb5cc_cdw"
        for name in required_hive_apps
    ),
    "VW live-config merge must add FILE cache to every required Hive application",
)
vw_check = subprocess.run(
    [
        "python3",
        "-c",
        vw_check_task["ansible.builtin.command"]["argv"][2],
        "FILE:/tmp/krb5cc_cdw",
        json.dumps(required_hive_apps),
    ],
    input=json.dumps(
        {
            "config": {
                **vw_merged_config,
                "commonConfigs": {"configBlocks": []},
            }
        }
    ),
    text=True,
    capture_output=True,
    check=False,
)
require(
    vw_check.returncode == 0,
    "Hive FILE-cache convergence must use required application settings when "
    "the private API omits common configuration",
)

for command in (
    "'describe-dbc-config'",
    "'update-dbc'",
    "'start-dbc'",
):
    require(command in followup, f"missing supported CDW API command {command}")
require("'create-vw'" in vw_tasks, "missing supported CDW API command 'create-vw'")
require(
    "/dwx/api/v2/environments/" in dwx_module
    and "/llaps?start" in dwx_module
    and "/authenticate/login?" in dwx_module
    and "/authenticate/callback/local" in dwx_module
    and "NoRedirectHandler" in dwx_module
    and "cdw_private_dwx:" in vw_tasks,
    "Hive reduced-resource creation must use the exact DWX v2 UI route",
)
require(
    'cluster_id: "{{ ecs_cdw_cluster.cluster.id }}"' in vw_tasks,
    "Hive DWX creation must key the v2 route by CDW cluster ID",
)
require(
    '"activate_environment"' in dwx_module
    and "environmentCrn=" in dwx_module
    and "operation: activate_environment" in (
        root
        / "ansible-playbooks/roles/ecs/tasks/ecs_data_service_cdw_start.yml"
    ).read_text(),
    "Low Resource Mode activation must use the exact DWX v2 route",
)
for exact_field in (
    "computeName",
    "warehouseId",
    "tShirtSize",
    "resourceTemplate",
    "resourcePool",
    "imageVersion",
    "hueImageVersion",
    "autoScaling",
    "queryIsolation",
    "enableSSO",
    "hiveserverHaMode",
    "logQueries",
    "EBSLLAPSpillGB",
    "additionalQuota",
):
    require(
        exact_field in vw_tasks,
        f"exact DWX Hive payload is missing {exact_field}",
    )
require(
    "no_log: true" in vw_tasks
    and '"password": {"type": "str", "required": True, "no_log": True}' in dwx_module
    and "CookieJar()" in dwx_module
    and "cdp-pvt-session-token" in dwx_module,
    "DWX login and cookie-bearing creation must remain secret",
)

require(
    "'describe-vw-config'" in vw_tasks
    and "'update-vw'" in vw_tasks
    and "ecs_cdw_vw_file_ccache_config_effective.stdout" in vw_tasks,
    "Virtual Warehouse FILE-cache configuration must converge through the supported API",
)
require(
    "Check {{ ecs_cdw_vw.type }} FILE credential cache" in vw_tasks
    and "ecs_cdw_vw_ccache_check.rc | default(3) == 3" in vw_tasks,
    "Virtual Warehouse FILE-cache updates must be idempotent",
)

require(
    followup.count("ecs_cdw_dbc_file_ccache_config_effective.stdout") == 2
    and followup.count("ecs_cdw_dbc_file_ccache_config | to_json") == 2,
    "DBC updates must use a live-config merge driven by the shared FILE-cache config",
)
require(
    vw_tasks.count("ecs_cdw_vw_file_ccache_config | to_json") == 1,
    "VW creation must use the shared FILE-cache config exactly once",
)
require(
    "hiveserver2-0 query-executor-0-0" in vw_tasks
    and "Require Hive pods to use FILE credential cache" in vw_tasks
    and "KRB5CCNAME" in vw_tasks,
    "Hive warehouse convergence must verify FILE cache in generated pods",
)
require(
    followup.count('.get("KRB5CCNAME", "")') == 3,
    "DBC configuration must be inspected before, during, and after reconciliation",
)
require(
    followup.count("if isinstance(payload, str):") == 5
    and followup.count("payload = json.loads(payload)") == 5,
    "JSON parsers must unwrap registered stdout when Ansible preserves it as text",
)
require(
    "Merge database catalog FILE cache into live metastore configuration" in followup
    and 'config.get("applicationConfigs", {})' in followup
    and "copy.deepcopy(block)" in followup
    and '"configBlocks": [env]' in followup
    and 'key_values["KRB5CCNAME"] = desired' in followup,
    "DBC reconciliation must build a minimal metastore patch from the live env config",
)
require(
    'stdin: "{{ ecs_cdw_dbc_config.stdout | to_json }}"' in followup,
    "DBC config must cross the command stdin boundary as JSON",
)
require(
    'stdin: "{{ ecs_cdw_dbc_config_converged.stdout | to_json }}"' in followup,
    "converged DBC config must be verified across the command stdin boundary",
)
require(
    "Read converged database catalog service configuration" in followup
    and 'is search(\'"id"\\s*:\\s*"env"\')' in followup
    and '\'"KRB5CCNAME"\\s*:\\s*"\''
    in followup
    and "ecs_cdw_workload_krb5ccname | regex_escape" in followup
    and 'retries: "{{ ecs_cdw_workload_refresh_retries | int }}"' in followup,
    "converged DBC reads must poll through CDW configuration propagation until "
    "the env FILE-cache block is visible",
)
require(
    "ecs_cdw_catalog_kubernetes_pods.stdout" in followup
    and "| default({})" in followup
    and (followup + vw_tasks).count("| to_json") >= 8,
    "Kubernetes health input must cross the command stdin boundary as JSON",
)
require(
    "failed_when: ecs_cdw_dbc_ccache_check.rc not in [0, 3]" in followup,
    "DBC comparison must distinguish equal from update-required",
)
require(
    "'--force-refresh'" in followup
    and "Verify generated metastore FILE credential cache" in followup,
    "persisted DBC config must force-refresh and verify the generated metastore pod",
)
require(
    "failed to acquire lease|already leased by operation" in followup
    and "operation is not allowed in '(starting|stopping|updating)' state"
    in followup
    and "Require database catalog FILE cache update" in followup
    and "ecs_cdw_workload_refresh_retries" in followup,
    "transient DBC update leases and lifecycle states must be retried within "
    "the bounded refresh window",
)
require(
    "Detect fresh catalog FILE cache bootstrap requirement" in followup
    and "Read initial generated metastore FILE credential cache" in followup
    and "Read initial generated metastore readiness" in followup
    and "Read initial generated metastore logs" in followup
    and "Read previous generated metastore logs" in followup
    and "is not search(" in followup
    and "running|stopped|suspended|deactivated|" in followup
    and "Keep metastore on FILE cache until CDW persists the catalog setting"
    in followup
    and "Persist database catalog FILE credential cache through CDW API" in followup
    and "statefulset/metastore" in followup
    and "pod/metastore-0" in followup
    and "--ignore-not-found=true" in followup
    and "pod_exists=false" in followup
    and "pod_ready=" in followup
    and "No KCM server|default ccache.*KCM|KCM server" in followup
    and "config_is_converged" in followup
    and "CDW API and generated metastore persist ${desired}; pod is Ready."
    in followup
    and '[[ "${pod_ready}" == true ]]' in followup
    and 'metastore template cache=%s pod cache=%s ready=%s' in followup
    and "operation is not allowed in '(starting|stopping|updating)' state"
    in followup,
    "fresh catalogs in Starting or Updating with a stale metastore pod must "
    "keep the FILE cache applied until the supported API persists it",
)
require(
    followup.index(
        "Keep metastore on FILE cache until CDW persists the catalog setting"
    )
    < followup.index("Persist database catalog FILE credential cache through CDW API"),
    "fresh catalog metastore bootstrap must precede the first update-dbc attempt",
)
require(
    followup.index("delete pod/metastore-0 --wait=false --ignore-not-found=true")
    < followup.index("if [[ ${config_rc} -eq 0 ]] && config_is_converged"),
    "fresh catalog recovery must repair a stale generated pod before accepting "
    "an already-persisted API setting",
)
guarded_section = followup.split(
    "- name: Keep metastore on FILE cache until CDW persists the catalog setting",
    1,
)[1].split(
    "- name: Persist database catalog FILE credential cache through CDW API",
    1,
)[0]
require(
    not re.search(r"\}\}\n\s+--", guarded_section),
    "guarded recovery commands must use shell continuations before option lines",
)
require(
    "{{ ecs_coredns_kubectl_path | quote }} \\" in guarded_section
    and "{{ ecs_data_services_cdp_cli_prefix | map('quote') | join(' ') }} \\"
    in guarded_section,
    "kubectl and CDP CLI multiline commands must remain single shell commands",
)
require(
    'if [[ ${update_rc} -eq 0 ]]; then' in guarded_section
    and 'sleep "${delay}"' in guarded_section
    and 'CDW API and generated metastore persist ${desired}; pod is Ready.'
    in guarded_section,
    "fresh catalog recovery must not succeed on update-dbc acceptance before "
    "the generated metastore pod is Ready",
)
refresh_section = followup.split(
    "- name: Refresh database catalog workloads after FILE cache reconciliation",
    1,
)[1].split("- name: Require database catalog workload refresh", 1)[0]
require(
    "ecs_cdw_dbc_ccache_guarded_update" not in refresh_section,
    "fresh guarded recovery must not force-refresh a catalog in Accepted or "
    "another natural activation state",
)
require(
    "ecs_cdw_dbc_ccache_update" in refresh_section
    and "ecs_cdw_dbc_ccache_update.rc | default(1) == 0" in refresh_section,
    "a successful config update for an already Running catalog must force "
    "a workload refresh before convergence is verified",
)
require(
    "another operation[^\\\\n]*already in progress" in followup
    and "can't start DB Catalog in status " in followup
    and "'(starting|stopping|updating)'" in followup
    and "Require database catalog workload refresh" in followup,
    "transient DBC start leases and lifecycle states must be retried before "
    "catalog readiness checks",
)
require(
    "ecs_cdw_catalog_initial_status" in followup
    and "stopped|suspended|deactivated" in followup,
    "stopped catalogs must be started even when config and pods are already converged",
)
require(
    followup.index("Persist database catalog FILE credential cache through CDW API")
    < followup.index("\n    - name: Wait for default database catalog\n"),
    "DBC cache must be configured before waiting for Running",
)
for forbidden in (
    "rollout status",
    "ecs_data_service_cdw_reconcile_workload_ccache.yml",
    "ecs_data_service_cdw_reconcile_vw_ccaches.yml",
):
    require(forbidden not in followup, f"forbidden controller mutation remains: {forbidden}")

for option in (
    "'--impala-options'",
    "'--impala-ha-settings'",
    "'--autoscaling'",
    "'--additional-quota'",
):
    require(option in vw_tasks, f"missing configurable Impala option {option}")

for unsupported_private_option in (
    "'--impala-query-log'",
    "'--no-impala-query-log'",
):
    require(
        unsupported_private_option not in vw_tasks,
        f"public-only option must not be submitted to private CDP: {unsupported_private_option}",
    )

require(
    "Validate configured Trino Virtual Warehouse settings" in followup,
    "Trino settings must be validated before creation",
)
require(
    "ecs_cdw_trino_autoscaling | to_json" in vw_tasks,
    "configured Trino autoscaling must be passed to create-vw",
)
require(
    "ecs_cdw_trino_additional_quota | to_json" in vw_tasks,
    "configured Trino additional quota must be passed to create-vw",
)
require(
    "Converge CDW Virtual Warehouses sequentially" in followup
    and "loop_var: ecs_cdw_vw" in followup,
    "Virtual Warehouses must be converged one at a time in deterministic order",
)
require(
    group_vars["ecs_cdw_virtual_warehouse_types"] == ["hive", "impala", "trino"]
    and "ecs_cdw_virtual_warehouse_types_effective" in followup
    and "| type_debug" in followup
    and "difference(['hive', 'impala', 'trino'])" in followup,
    "Hive must be the capacity-safe default and optional warehouse types must be validated",
)
vw_task_names = [task["name"] for task in vw_task_list]
require(
    vw_task_names.index("CDW VW | Inspect {{ ecs_cdw_vw.type }} Virtual Warehouse")
    < vw_task_names.index("CDW VW | Create missing {{ ecs_cdw_vw.type }} Virtual Warehouse")
    < vw_task_names.index("CDW VW | Wait for {{ ecs_cdw_vw.type }} terminal status")
    < vw_task_names.index("CDW VW | Require healthy {{ ecs_cdw_vw.type }} Virtual Warehouse"),
    "each Virtual Warehouse must be inspected, created, and verified before the next",
)
require(
    "running|stopped|suspended|failed|error" in vw_tasks
    and "running|stopped|suspended" in vw_tasks,
    "Virtual Warehouse waits must accept healthy autosuspended rerun states",
)
require(
    "Wait for new {{ ecs_cdw_vw.type }} creation to settle" in vw_tasks
    and "Require successful new {{ ecs_cdw_vw.type }} creation" in vw_tasks,
    "new Impala and Trino warehouses must settle before update-vw reconciliation",
)
require(
    "No config changes detected" in vw_tasks
    and "ecs_cdw_vw.type == 'impala'" in vw_tasks,
    "Impala reconciliation must accept the private API's idempotent no-change response",
)

require(
    group_vars["ecs_cdw_workload_krb5ccname"]
    == "FILE:/tmp/krb5cc_metastore",
    "DBC cache path changed",
)
require(
    group_vars["ecs_cdw_workload_refresh_retries"] == 60
    and group_vars["ecs_cdw_workload_refresh_delay"] == 10,
    "DBC workload refresh wait must remain bounded to ten minutes",
)
require(
    group_vars["ecs_cdw_vw_krb5ccname"] == "FILE:/tmp/krb5cc_cdw",
    "VW cache path changed",
)
require(
    group_vars["ecs_cdw_vw_file_ccache_applications"]["hive"]
    == ["hiveserver2", "query-coordinator", "query-executor"],
    "Hive FILE-cache application coverage changed",
)
require(
    group_vars["ecs_cdw_vw_file_ccache_reconcile_types"] == ["hive", "impala"],
    "VW config reconciliation must remain limited to CLI-supported types",
)
require(
    "format"
    not in group_vars["ecs_cdw_dbc_file_ccache_config"]["applicationConfigs"][
        "metastore"
    ]["configBlocks"][0],
    "DBC payload must match pinned CLI schema (id/content only)",
)
require(
    group_vars["ecs_cdw_dbc_file_ccache_config"]["applicationConfigs"]["metastore"][
        "configBlocks"
    ][0]
    ["content"]["keyValues"]["KRB5CCNAME"]
    == "{{ ecs_cdw_workload_krb5ccname }}",
    "DBC config must reference the authoritative variable",
)
require(
    "format"
    not in group_vars["ecs_cdw_vw_file_ccache_config"]["commonConfigs"][
        "configBlocks"
    ][0],
    "Virtual Warehouse payload must match pinned CLI schema (id/content only)",
)
require(
    group_vars["ecs_cdw_vw_file_ccache_config"]["commonConfigs"]["configBlocks"][0]
    ["content"]["keyValues"]["KRB5CCNAME"]
    == "{{ ecs_cdw_vw_krb5ccname }}",
    "VW config must reference the authoritative variable",
)
require(group_vars["ecs_cdw_vw_tshirt_size"] == "xsmall", "minimum size changed")
require(group_vars["ecs_cdw_hive_dwx_v2_create"] is True, "exact Hive creation disabled")
require(
    group_vars["ecs_cdw_hive_autoscaling"]
    == {
        "minClusters": 1,
        "waitTimeSeconds": 60,
        "maxQueries": 2,
        "maxNodesPerQuery": 4,
        "maxClusters": 3,
        "nodeCount": 3,
        "EBSLLAPCache": False,
        "autoScaleType": "Wait Time",
        "autoSuspendTimeoutSeconds": 300,
        "disableAutoSuspend": False,
        "enableQueryIsolation": False,
    },
    "captured Hive autoscaling payload changed",
)
require(
    group_vars["ecs_cdw_low_resource_mode"] is True,
    "fresh CDW activation must default to Low Resource Mode",
)
require(
    group_vars["ecs_cdw_dwx_v2_activate"] is True
    and group_vars["ecs_cdw_activation_env_bootstrap"] == {"proxyInfo": {}},
    "captured private activation payload changed",
)
require(
    group_vars["ecs_cdw_vw_resource_template_name"] == "Reduced resources",
    "warehouse resource template default changed",
)
require(
    group_vars["ecs_cdw_vw_resource_pool"]
    == "root.{{ ecs_cdp_environment_name }}.cdw",
    "CDW resource pool changed",
)
require(
    group_vars["ecs_cdw_impala_ha_settings"]["highAvailabilityMode"]
    == "DISABLED",
    "Impala HA default changed",
)
require(
    group_vars["ecs_cdw_impala_autoscaling"]["minClusters"] == 1
    and group_vars["ecs_cdw_impala_autoscaling"]["maxClusters"] == 5,
    "Impala autoscaling defaults changed",
)
require(
    "ecs_cdw_impala_query_log" not in group_vars,
    "public-only Impala query logging option must not be configurable",
)
require(
    group_vars["ecs_cdw_trino_autoscaling"] == {},
    "Trino autoscaling must remain empty by default",
)
require(
    group_vars["ecs_cdw_trino_additional_quota"] == {"cpu": 0.0, "memory": 0},
    "Trino additional quota defaults changed",
)

print("CDW supported API ccache and warehouse setting checks passed")
PY
