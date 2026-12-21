#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "$repo_root" <<'PY'
from pathlib import Path
import sys
import yaml

root = Path(sys.argv[1])
group_vars = yaml.safe_load(
    (root / "ansible-playbooks/group_vars/all.yml").read_text()
)
assert group_vars["ecs_radar_enabled"] is True
assert group_vars["ecs_radar_version"] == "1.22.2"
assert group_vars["ecs_radar_helm_version"] == "3.19.4"
assert group_vars["ecs_radar_ingress_hostname"] == "radar.{{ ecs_app_domain }}"
assert group_vars["ecs_radar_ingress_auth_secret"] == "radar-basic-auth"
assert group_vars["ecs_opencost_enabled"] is True
assert group_vars["ecs_opencost_version"] == "2.5.36"
assert group_vars["ecs_opencost_cluster_domain"] == "cluster.local"
assert group_vars["ecs_opencost_prometheus_namespace"] == "infra-prometheus"
assert (
    group_vars["ecs_opencost_prometheus_service"]
    == "infra-prometheus-operator-prometheus"
)

setup = yaml.safe_load(
    (root / "ansible-playbooks/roles/ecs/tasks/setup_cluster.yml").read_text()
)
setup_by_name = {task.get("name"): task for task in setup}
radar_import = setup_by_name["Install Skyhook Radar Kubernetes dashboard"]
assert radar_import["ansible.builtin.import_tasks"] == "ecs_install_radar.yml"
assert "ecs_radar_enabled | default(false) | bool" in radar_import["when"]

radar_tasks = yaml.safe_load(
    (
        root
        / "ansible-playbooks/roles/ecs/tasks/ecs_install_radar.yml"
    ).read_text()
)
radar_task_names = {task.get("name") for task in radar_tasks}
for name in (
    "Radar | Resolve authenticated portal proxy availability",
    "Radar | Report port-forward fallback when portal proxy is unavailable",
    "Radar | Install checksum-verified Helm binary",
    "Radar | Resolve OpenCost Prometheus endpoint",
    "Radar | Resolve Prometheus endpoint",
    "Radar | Discover infra-prometheus ServiceMonitor release label",
    "Radar | Render OpenCost values",
    "Radar | Install or upgrade pinned OpenCost release",
    "Radar | Verify OpenCost deployment rollout",
    "Radar | Wait for OpenCost metrics in infra-prometheus",
    "Radar | Reconcile ingress authentication secret",
    "Radar | Render read-only Helm values",
    "Radar | Install or upgrade pinned Helm release",
    "Radar | Verify deployment rollout",
    "Radar | Verify service health through Kubernetes API proxy",
):
    assert name in radar_task_names
radar_by_name = {task.get("name"): task for task in radar_tasks}
proxy_resolution = radar_by_name[
    "Radar | Resolve authenticated portal proxy availability"
]
proxy_expression = proxy_resolution["ansible.builtin.set_fact"][
    "ecs_radar_portal_proxy_effective"
]
assert "caddy_vhost_enabled | default(false) | bool" not in proxy_expression
assert "deployment_portal_basic_auth_enabled | default(false) | bool" in proxy_expression
prometheus_expression = radar_by_name[
    "Radar | Resolve Prometheus endpoint"
]["ansible.builtin.set_fact"]["ecs_radar_prometheus_url_effective"]
assert "else '/prometheus'" in prometheus_expression
assert "ecs_opencost_prometheus_url_effective" in prometheus_expression
opencost_install = radar_by_name[
    "Radar | Install or upgrade pinned OpenCost release"
]["ansible.builtin.command"]["argv"]
assert "--version" in opencost_install
assert "{{ ecs_opencost_version }}" in opencost_install
assert "--atomic" in opencost_install
metric_probe = radar_by_name[
    "Radar | Wait for OpenCost metrics in infra-prometheus"
]["ansible.builtin.command"]["argv"]
assert any("node_total_hourly_cost" in arg for arg in metric_probe)
report_access = radar_by_name["Radar | Report access"]["ansible.builtin.debug"]["msg"]
assert "ecs_radar_portal_proxy_effective | default(false) | bool" in report_access
health_probe = radar_by_name[
    "Radar | Verify service health through Kubernetes API proxy"
]["ansible.builtin.command"]["argv"]
assert "get" in health_probe
assert "--raw" in health_probe
assert any("services/http:" in arg and "/proxy/api/health" in arg for arg in health_probe)

values = (
    root / "ansible-playbooks/roles/ecs/templates/ecs_radar_values.yml.j2"
).read_text()
for required in (
    "helm: false",
    "secrets: false",
    "podExec: false",
    "portForward: false",
    "disableExec: true",
    "enabled: false",
    "nginx.ingress.kubernetes.io/whitelist-source-range",
    "nginx.ingress.kubernetes.io/auth-type: basic",
    "nginx.ingress.kubernetes.io/auth-secret",
):
    assert required in values

opencost_values = (
    root / "ansible-playbooks/roles/ecs/templates/ecs_opencost_values.yml.j2"
).read_text()
for required in (
    'clusterName: "{{ ecs_opencost_cluster_domain }}"',
    "mcp:",
    "enabled: false",
    'url: "{{ ecs_opencost_prometheus_url_effective }}"',
    'serviceName: "{{ ecs_opencost_prometheus_service }}"',
    "serviceMonitor:",
    'release: "{{ ecs_opencost_service_monitor_release.stdout | trim }}"',
    "name: opencost-configs",
    "mountPath: /var/configs",
):
    assert required in opencost_values

caddy = (
    root / "ansible-playbooks/templates/deployment_portal_Caddyfile_vhosts.inc.j2"
).read_text()
assert "caddy_vhost_urls.radar.hostname" in caddy
assert "basic_auth" in caddy
assert "deployment_portal_basic_auth_enabled | default(false) | bool" in caddy
assert "reverse_proxy http://{{ ecs_radar_ingress_hostname }}" in caddy
assert "header_up Host {{ ecs_radar_ingress_hostname }}" in caddy

main_caddy = (
    root / "ansible-playbooks/templates/deployment_portal_Caddyfile.j2"
).read_text()
assert "not (caddy_vhost_enabled | default(false) | bool)" in main_caddy
assert "caddy_vhost_urls_external.radar.hostname" in main_caddy
assert "reverse_proxy http://{{ ecs_radar_ingress_hostname }}" in main_caddy

portal_verify = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks/verify_deployment_portal_caddy.yml"
).read_text()
assert "Wait for Caddy HTTPS port required by secure portal routes" in portal_verify
assert "Verify authenticated Radar proxy through local Caddy HTTPS" in portal_verify
assert "caddy_vhost_urls_external.radar.hostname" in portal_verify

portal_facts = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks/build_deployment_portal_facts.yml"
).read_text()
radar_portal_fact = portal_facts.split("radar_url_portal:", 1)[1].split(
    "cm_service_id:", 1
)[0]
assert "caddy_vhost_enabled | default(false) | bool" not in radar_portal_fact
assert "Build dedicated Radar proxy URL map when general Caddy vhosts are disabled" in portal_facts
assert "Keep primary Caddy vhost map empty when general vhosts are disabled" in portal_facts

portal = (
    root
    / "ansible-playbooks/roles/deployment_portal/templates/deployment_portal_index.html.j2"
).read_text()
assert "Radar" in portal
assert "Authenticated Kubernetes operations" in portal
assert "else ctx.ecs.radar_url_direct" not in portal

standalone = (
    root / "ansible-playbooks/38_setup_ecs_radar.yml"
).read_text()
assert "tasks_from: ecs_install_radar" in standalone

print("ECS Radar integration checks passed")
PY
