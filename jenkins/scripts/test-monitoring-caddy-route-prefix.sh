#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "$repo_root" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
role_templates = root / "ansible-playbooks/roles/deployment_portal/templates"
compat_templates = root / "ansible-playbooks/templates"
caddy = (role_templates / "deployment_portal_Caddyfile.j2").read_text()
compat_caddy = (compat_templates / "deployment_portal_Caddyfile.j2").read_text()
monitoring_env = (role_templates / "monitoring_docker-compose.env.j2").read_text()
compat_monitoring_env = (
    compat_templates / "monitoring_docker-compose.env.j2"
).read_text()
datasources = (role_templates / "grafana_datasources.yml.j2").read_text()
compat_datasources = (compat_templates / "grafana_datasources.yml.j2").read_text()
prometheus = (role_templates / "monitoring_prometheus.yml.j2").read_text()
compat_prometheus = (compat_templates / "monitoring_prometheus.yml.j2").read_text()
blackbox_targets = (
    role_templates / "monitoring_blackbox_probe_targets.j2"
).read_text()
compat_blackbox_targets = (
    compat_templates / "monitoring_blackbox_probe_targets.j2"
).read_text()
verify = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks"
    / "verify_deployment_portal_monitoring.yml"
).read_text()
sync = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks"
    / "sync_deployment_portal_monitoring.yml"
).read_text()
cadvisor_enroll = (
    root
    / "ansible-playbooks/roles/monitoring/tasks/install_cadvisor_host.yml"
).read_text()
group_vars = (root / "ansible-playbooks/group_vars/all.yml").read_text()
compat_verify = (
    root / "ansible-playbooks/common_tasks/verify_deployment_portal_monitoring.yml"
).read_text()

assert caddy == compat_caddy
assert monitoring_env == compat_monitoring_env
assert datasources == compat_datasources
assert prometheus == compat_prometheus
assert blackbox_targets == compat_blackbox_targets
assert "name: deployment_portal" in compat_verify
assert "tasks_from: verify_deployment_portal_monitoring" in compat_verify
assert (
    "{% set _monitoring_path_handler = 'handle_path' "
    "if (caddy_vhost_enabled | default(false) | bool) else 'handle' %}"
) in caddy
for service in ("grafana", "prometheus", "alertmanager"):
    assert f"{{{{ _monitoring_path_handler }}}} /{service}/*" in caddy

assert (
    "PROMETHEUS_WEB_ROUTE_PREFIX={{ ('/' if "
    "(caddy_vhost_enabled | default(false) | bool) else '/prometheus')"
) in monitoring_env
assert (
    "ALERTMANAGER_WEB_ROUTE_PREFIX={{ ('/' if "
    "(caddy_vhost_enabled | default(false) | bool) else '/alertmanager')"
) in monitoring_env
assert (
    "url: http://{{ monitoring_prometheus_container }}:9090{{ '' if "
    "(caddy_vhost_enabled | default(false) | bool) else '/prometheus' }}"
) in datasources
assert (
    "url: http://{{ monitoring_alertmanager_container }}:9093{{ '' if "
    "(caddy_vhost_enabled | default(false) | bool) else '/alertmanager' }}"
) in datasources
assert "metrics_path: /prometheus/metrics" in prometheus
assert "path_prefix: /alertmanager" in prometheus
assert "cm_https_port | default(7183)" in blackbox_targets
for service, port, prefix in (
    ("grafana", "3000", "/grafana"),
    ("prometheus", "9090", "/prometheus"),
    ("alertmanager", "9093", "/alertmanager"),
):
    assert (
        f":{port}{{{{ '' if (caddy_vhost_enabled | default(false) | bool) "
        f"else '{prefix}' }}}}"
    ) in blackbox_targets
assert '"{{ _monitoring_local_base }}/prometheus/-/healthy"' in verify
assert '"{{ _monitoring_local_base }}/grafana/login"' in verify
assert "/api/datasources/uid/prometheus/health" in verify
assert "up%7Bjob%3D%22prometheus%22%7D" in verify
assert "_monitoring_grafana_prometheus_url_expected" in sync
assert "_monitoring_prometheus_api_prefix_sync" in sync
assert "Check active Prometheus route prefix" in sync
assert "Recreate Prometheus when active route prefix is stale" in sync
assert "/api/datasources/uid/prometheus" in sync
assert "'--force-recreate'," in sync
assert "'grafana'" in sync
assert "'prometheus'" in sync
assert (
    "_monitoring_grafana_prometheus_datasource.json.url | default('')"
    in sync
)
assert "scripts/lib/resolve_cadvisor_runtime.sh" in cadvisor_enroll
assert "split('|') | first" in cadvisor_enroll
assert "_cadvisor_container_runtime == 'docker'" in cadvisor_enroll
assert "Detect optional host cAdvisor runtime paths" in cadvisor_enroll
assert "_cadvisor_detected_runtime_args" in cadvisor_enroll
assert "'/var/lib/docker', false" in cadvisor_enroll
assert "'/var/lib/containerd', false" in cadvisor_enroll
assert "Verify host cAdvisor publishes baseline cgroup metrics" in cadvisor_enroll
assert "cadvisor_version_info" in cadvisor_enroll
assert "container_cpu_usage_seconds_total" in cadvisor_enroll
assert 'id="/"' in cadvisor_enroll
assert "container_last_seen[{][^}\\\\n]*name=" not in cadvisor_enroll
for group_name in ("ecs-masters", "ecs-workers"):
    assert f"  - {group_name}" in group_vars

print("monitoring Caddy route-prefix checks passed")
PY
