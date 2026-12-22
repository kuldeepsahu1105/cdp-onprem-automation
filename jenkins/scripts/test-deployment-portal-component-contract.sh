#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "${repo_root}" <<'PY'
from pathlib import Path
import json
import sys

root = Path(sys.argv[1])
portal_templates = root / "ansible-playbooks/roles/deployment_portal/templates"
portal_playbook = (root / "ansible-playbooks/10_setup_deployment_portal.yml").read_text()
monitoring_playbook = (
    root / "ansible-playbooks/32_setup_monitoring_stack.yml"
).read_text()
portal_refresh_playbook = (
    root / "ansible-playbooks/35_refresh_deployment_portal.yml"
).read_text()
portal_sync = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks/sync_deployment_portal_content.yml"
).read_text()
monitoring_sync = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks/sync_deployment_portal_monitoring.yml"
).read_text()
monitoring_deploy = (
    root / "ansible-playbooks/roles/monitoring/tasks/deploy_stack.yml"
).read_text()
index = (portal_templates / "deployment_portal_index.html.j2").read_text()
legacy_index = (
    root / "ansible-playbooks/templates/deployment_portal_index.html.j2"
).read_text()
endpoints = (portal_templates / "deployment_portal_endpoints.j2").read_text()
base_urls = (
    portal_templates
    / "deployment_portal_base_cluster_portal_urls.j2"
).read_text()
sanitized_links = (
    portal_templates
    / "deployment_portal_sanitized_data_service_links.j2"
).read_text()
facts = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks/build_deployment_portal_facts.yml"
).read_text()
load_host_facts = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks/deployment_portal_load_host_facts.yml"
).read_text()
deployed_services = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks/discover_deployment_portal_cm_deployed_services.yml"
).read_text()
model_registry = (
    root / "ansible-playbooks/roles/ecs/tasks/ecs_data_service_model_registry.yml"
).read_text()
blackbox = (
    root
    / "ansible-playbooks/roles/deployment_portal/templates/monitoring_blackbox_probe_targets.j2"
).read_text()
portal_gate = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks/resolve_deployment_portal_caddy_enabled.yml"
).read_text()
setup_controller = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks/setup_controller.yml"
).read_text()
group_vars = (root / "ansible-playbooks/group_vars/all.yml").read_text()
compose = (
    portal_templates / "deployment_portal_docker-compose.yml.j2"
).read_text()
operator_access = (
    portal_templates / "deployment_portal_operator_access.html.j2"
).read_text()
monitoring_compose = (
    portal_templates / "monitoring_docker-compose.yml.j2"
).read_text()
monitoring_env = (
    portal_templates / "monitoring_docker-compose.env.j2"
).read_text()
monitoring_prometheus = (
    portal_templates / "monitoring_prometheus.yml.j2"
).read_text()
live_stats = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks/collect_deployment_portal_live_stats.yml"
).read_text()
live_stats_payload = (
    portal_templates / "deployment_portal_live_stats_payload.j2"
).read_text()
live_stats_json = (
    portal_templates / "deployment_portal_live_stats.json.j2"
).read_text()
legacy_live_stats_payload = (
    root / "ansible-playbooks/templates/deployment_portal_live_stats_payload.j2"
).read_text()
legacy_live_stats_json = (
    root / "ansible-playbooks/templates/deployment_portal_live_stats.json.j2"
).read_text()
pvc_setup = (root / "ansible-playbooks/pvc_setup.sh").read_text()
postgres_dashboard_path = (
    root / "ansible-playbooks/files/grafana_dashboards/postgres_cm_database.json"
)
postgres_dashboard = json.loads(postgres_dashboard_path.read_text())

for component in (
    "Cloudera Manager",
    "pgAdmin",
    "Grafana",
    "Prometheus",
    "Alertmanager",
    "cAdvisor",
    "FreeIPA",
    "ECS",
    "Deployment portal",
):
    assert component in index or component in endpoints, component

assert "ctx.data_services.links | default([])" in index
assert "ctx.ecs.links | default([])" in index
assert "ctx.base_cluster.links | default([])" in index
assert "else ctx.ecs.radar_url_direct" not in index
assert "Kubernetes UI (Radar)" in index
assert index == legacy_index
assert "ls | to_json(sort_keys=false)" in index
assert "ls | tojson" not in index
assert "deployment_portal_data_service_links" in sanitized_links
assert "deployment_portal_dynamic_links" in facts
assert "Discover Cloudera Manager ECS links before deployment-aware URL gating" in facts
assert "Mark ECS deployed when Cloudera Manager exposes a numeric service ID" in facts
assert "Mark base cluster deployed when ECS is confirmed" in facts
assert facts.index("Mark ECS deployed when Cloudera Manager exposes a numeric service ID") < facts.index("Check whether Radar is deployed on ECS")
assert "Query base cluster services when PostgreSQL discovery is unavailable" in facts
assert "deployment_portal_base_cluster_services_probe.json['items']" in facts
assert "deployment_portal_base_cluster_portal_urls.links | default([])" in facts
assert "deployment_portal_ecs_ds_links" in facts
assert "deployment_portal_sanitized_data_service_links" in facts
assert "enroll_monitoring_exporters.yml" not in portal_playbook
assert "enroll_monitoring_exporters.yml" not in portal_refresh_playbook
assert "enroll_monitoring_exporters.yml" in monitoring_playbook
assert sum(
    "enroll_monitoring_exporters.yml" in playbook.read_text()
    for playbook in (root / "ansible-playbooks").glob("[0-9][0-9]_*.yml")
) == 1
assert "deployment_portal_manage_monitoring_stack: false" in portal_playbook
assert "detect_deployment_portal_monitoring.yml" in setup_controller
assert setup_controller.index("detect_deployment_portal_monitoring.yml") < setup_controller.index(
    "build_deployment_portal_facts.yml"
)
assert "detect_deployment_portal_monitoring" not in portal_sync
assert "Sync monitoring stack configuration" not in portal_sync
assert "verify_deployment_portal_monitoring.yml" not in portal_sync
assert "Sync monitoring stack configuration" in monitoring_sync
assert "verify_deployment_portal_monitoring.yml" in monitoring_sync
assert "tasks_from: sync_deployment_portal_monitoring" in monitoring_deploy
assert "sync_deployment_portal_monitoring" not in portal_playbook
assert "sync_deployment_portal_monitoring" not in portal_refresh_playbook
for add_on in (
    "HDFS NameNode UI",
    "Ozone Recon UI",
    "Ranger Admin",
    "Knox Gateway",
):
    assert add_on in base_urls, add_on
for service in ("cdw", "cde", "cai", "model_registry"):
    assert f"- key: {service}" in facts
    assert service in blackbox

assert "Update portal catalog URL for Model Registry" in model_registry
assert "'model_registry'" in model_registry
assert "ecs_model_registry_subdomain" in model_registry
assert "{{ deployment_portal_enabled | default(true) | bool }}" in portal_gate
assert "and (caddy_vhost_enabled" not in portal_gate
assert "caddy_vhost_enabled: false" in group_vars
assert "caddy_vhost_dns_mode: classic_nipio" in group_vars
assert "Resolve whether the portal renders an IPA HTTPS listener" in facts
assert "and caddy_vhost_enabled | default(false) | bool" in facts
assert "and deployment_portal_has_ipa | bool" in facts
assert "deployment_portal_ipa_https_effective:" in load_host_facts
assert "Resolve whether Caddy requires an HTTPS listener" in facts
assert "deployment_portal_caddy_https_effective:" in load_host_facts
assert portal_sync.count("when: deployment_portal_caddy_https_effective | bool") >= 7
assert "Remove stale exported Caddy root CA when Caddy HTTPS is inactive" in portal_sync
assert compose.count("deployment_portal_caddy_https_effective | default(false) | bool") == 3
assert "deployment_portal_caddy_https_effective | default(false) | bool" in operator_access
assert "postgres_exporter:" in monitoring_compose
assert "DATA_SOURCE_NAME: ${POSTGRES_EXPORTER_DATA_SOURCE_NAME}" in monitoring_compose
assert "POSTGRES_EXPORTER_DATA_SOURCE_NAME=" in monitoring_env
assert "_postgres_exporter_host" in monitoring_env
assert ".get('postgresql', {}).get(" in monitoring_env
assert "job_name: postgres_cm" in monitoring_prometheus
assert "postgres_cm_database.json" in group_vars
assert "postgres-exporter:v0.21.1" in group_vars
assert "grafana/grafana:13.4.1" in group_vars
assert postgres_dashboard["uid"] == "cldr-postgres-cm"
assert any(
    "pg_database_size_bytes" in target.get("expr", "")
    for panel in postgres_dashboard["panels"]
    for target in panel.get("targets", [])
)
assert "/hosts?view=full" in live_stats
assert "/services?view=summary" in live_stats
assert "/parcels?view=summary" in live_stats
assert "failed_when: false" in live_stats
data_service_fallback = facts.split("_fallback_url:", 1)[1].split("_url:", 1)[0]
assert "deployment_portal_ecs_ds_catalog_cache_effective" not in data_service_fallback
assert "item.key in ['cdw', 'cde', 'cai']" in data_service_fallback
assert "deployment_portal_postgres_connect_host:" in load_host_facts
assert "hostvars['localhost']['deployment_portal_postgres_connect_host']" in load_host_facts
assert "runuser" in deployed_services
assert ":'base_cluster_name'" not in deployed_services
assert "replace(\"'\", \"''\")" in deployed_services
assert "Report optional CM database service discovery failure" in deployed_services
assert "PGPASSWORD:" not in deployed_services
assert "Mark ECS deployed when Cloudera Manager API confirms the service" in facts
assert live_stats_payload == legacy_live_stats_payload
assert live_stats_json == legacy_live_stats_json
assert "to_nice_json(sort_keys=false)" in live_stats_json
assert "cm_api_available: true" in live_stats_payload
assert "json['items']" in live_stats_payload
assert ".json.items" not in live_stats_payload
assert "rescue:" in live_stats
assert "keeping the inventory-only" in live_stats
assert "Query healthy Prometheus targets from portal ops host" in live_stats
monitoring_sync = (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks/sync_deployment_portal_monitoring.yml"
).read_text()
assert "Query healthy Prometheus targets after monitoring sync" in monitoring_sync
assert "Select portal snapshot source after monitoring sync" in monitoring_sync
assert "Normalize portal snapshot base after monitoring sync" in monitoring_sync
assert "_monitoring_post_sync_live_stats_raw | from_yaml" in monitoring_sync
assert "_monitoring_post_sync_live_stats_raw is mapping" in monitoring_sync
assert "_monitoring_post_sync_live_stats_base.get('poll', {})" in monitoring_sync
assert "Preserve normalized portal snapshot when post-sync Prometheus is unavailable" in monitoring_sync
assert "Merge post-sync live stats into deployment portal context" in monitoring_sync
assert monitoring_sync.index(
    "Merge post-sync live stats into deployment portal context"
) < monitoring_sync.index("Refresh deployment index after monitoring sync")
assert "deployment_portal_context" in monitoring_sync
assert "Refresh portal snapshot with post-sync Prometheus targets" in monitoring_sync
assert "'prometheus_targets_stale': false" in monitoring_sync
assert "when: _monitoring_post_sync_prometheus_targets_up is not none" in monitoring_sync
assert "prometheus_targets_up:" in live_stats
assert "Read previous portal live stats from ops host" in live_stats
assert "prometheus_targets_stale:" in live_stats
assert "prometheus_targets_collected_at:" in live_stats
assert "last known snapshot" in index
assert "Probe CM API from manager when controller cannot reach it" in live_stats
assert 'delegate_to: "{{ deployment_portal_live_cm_api_delegate_to }}"' in live_stats
assert "if (data.cm_api_available)" in index
assert "unknown service and parcel counts are shown as <code>—</code>, not zero" in index
assert "_maybe_refresh_deployment_portal" in pvc_setup
assert '[[ "$DEPLOY_PHASE" == "all" || "$DEPLOY_PHASE" == "full" ]]' in pvc_setup
assert '_maybe_refresh_deployment_portal "portal,ipa,identity,cdh,monitoring"' in pvc_setup
assert pvc_setup.count('_maybe_refresh_deployment_portal "portal,ipa,identity,cdh,monitoring,ecs"') >= 3
assert "deployment_portal_postgres_psql_path" in (
    root
    / "ansible-playbooks/roles/deployment_portal/tasks/discover_deployment_portal_cm_deployed_services.yml"
).read_text()
cache_resolution = facts.split(
    "- name: Resolve readable ECS data-service catalog cache", 1
)[1].split("- name: Read cached ECS data-service catalog", 1)[0]
assert "),\n        true" not in cache_resolution

retired_domain = "pvc" + ".cloudera-labs.com"
for path in root.rglob("*"):
    if (
        path.is_file()
        and ".git" not in path.parts
        and path.suffix in {".groovy", ".j2", ".json", ".md", ".py", ".sh", ".tf", ".yaml", ".yml"}
    ):
        assert retired_domain not in path.read_text(), path

print("Deployment portal component contract checks passed")
PY
