#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tasks_file="$repo_root/ansible-playbooks/roles/ecs/tasks/ecs_stage_coredns_bootstrap.yml"

python3 - "$tasks_file" <<'PY'
from pathlib import Path
import sys
import yaml

tasks = yaml.safe_load(Path(sys.argv[1]).read_text())
by_name = {task.get("name"): task for task in tasks}

assert "Initialize ECS CoreDNS bootstrap identity zones" in by_name
assert "Add ECS CoreDNS bootstrap reverse zones" in by_name

values = by_name["Build ECS CoreDNS bootstrap Helm values"][
    "ansible.builtin.set_fact"
]["ecs_coredns_bootstrap_helm_values"]
assert values["servers"][0]["zones"] == [{"zone": "."}]
assert values["servers"][0]["plugins"][-3:] == [
    {"name": "loop"},
    {"name": "reload"},
    {"name": "loadbalance"},
]
assert values["servers"][1]["zones"] == (
    "{{ ecs_coredns_bootstrap_identity_zones }}"
)
assert values["nodelocal"]["extraClusterDomains"] == ["{{ cluster_domain }}"]

manifest_task = by_name[
    "Stage persistent RKE2 CoreDNS forwarding policy before First Run"
]
content = manifest_task["ansible.builtin.copy"]["content"]
assert "ecs_coredns_bootstrap_helm_config" in content
assert "to_nice_yaml(indent=2, sort_keys=false)" in content
assert "{% for" not in content

# Exercise the exact nested document shape independently of Ansible variable
# substitution: both the Kubernetes object and valuesContent must parse.
embedded = {
    "servers": [
        {
            "zones": [{"zone": "."}],
            "use_tcp": True,
            "port": 53,
            "plugins": values["servers"][0]["plugins"],
        },
        {
            "zones": [
                {"zone": "cldr.internal.arpa"},
                {"zone": "31.172.in-addr.arpa"},
            ],
            "port": 53,
            "plugins": [
                {"name": "errors"},
                {"name": "cache", "parameters": "30"},
                {"name": "forward", "parameters": ". 172.31.76.55"},
            ],
        },
    ],
    "nodelocal": {"extraClusterDomains": ["cldr.internal.arpa"]},
}
manifest = {
    "apiVersion": "helm.cattle.io/v1",
    "kind": "HelmChartConfig",
    "metadata": {"name": "rke2-coredns", "namespace": "kube-system"},
    "spec": {"valuesContent": yaml.safe_dump(embedded, sort_keys=False)},
}
rendered = yaml.safe_dump(manifest, sort_keys=False)
parsed_manifest = yaml.safe_load(rendered)
parsed_values = yaml.safe_load(parsed_manifest["spec"]["valuesContent"])

assert parsed_values["servers"][1]["zones"][1]["zone"] == (
    "31.172.in-addr.arpa"
)
assert parsed_values["servers"][1]["plugins"][2]["parameters"] == (
    ". 172.31.76.55"
)
print("OK: ECS CoreDNS bootstrap manifest and embedded values parse")
PY
