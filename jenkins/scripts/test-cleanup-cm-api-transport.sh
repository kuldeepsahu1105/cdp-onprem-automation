#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"

python3 - \
  "$REPO_ROOT/ansible-playbooks/roles/cm_security/tasks/resolve_cm_api_transport.yml" \
  "$REPO_ROOT/ansible-playbooks/98_cleanup_cluster_services.yml" \
  "$REPO_ROOT/ansible-playbooks/99_cleanup.yml" \
  "$REPO_ROOT/ansible-playbooks/common_tasks/cleanup/delete_ecs_cluster_api.yml" \
  "$REPO_ROOT/ansible-playbooks/common_tasks/cleanup/resolve_cleanup_cm_api_endpoint.yml" <<'PY'
from pathlib import Path
import sys

transport = Path(sys.argv[1]).read_text()
targeted_cleanup = Path(sys.argv[2]).read_text()
full_cleanup = Path(sys.argv[3]).read_text()
ecs_cleanup = Path(sys.argv[4]).read_text()
cleanup_endpoint = Path(sys.argv[5]).read_text()

assert "or (cm_api_prefer_https | default(false) | bool)" in transport

for playbook in (targeted_cleanup, full_cleanup):
    assert "cm_api_prefer_https: true" in playbook
    assert "cm_api_url_force_refresh: true" in playbook
    assert playbook.index("common_tasks/set_cm_api_url.yml") < playbook.index(
        "common_tasks/resolve_cm_krb_api_url_from_facts.yml"
    )
    assert playbook.index("common_tasks/resolve_cm_krb_api_url_from_facts.yml") < playbook.index(
        "common_tasks/cleanup/resolve_cleanup_cm_api_endpoint.yml"
    )

assert "url: \"{{ cm_krb_api_url }}/clusters/" in ecs_cleanup
assert 'delegate_to: "{{ cm_api_uri_delegate_to }}"' in ecs_cleanup
assert "url: \"{{ cm_api_url }}/clusters/" not in ecs_cleanup
assert "cleanup_ecs_abort_active_commands: true" in targeted_cleanup
assert "cleanup_ecs_stop_before_delete: false" in targeted_cleanup
assert "/commands/{{ item.id }}/abort" in ecs_cleanup
assert "cleanup_ecs_active_commands_response.json.get('items', [])" in ecs_cleanup
assert "cleanup_ecs_active_commands_response.json.items" not in ecs_cleanup
assert "cleanup_ecs_stop_before_delete | default(true) | bool" in ecs_cleanup
assert "/services/{{ item.name | urlencode }}" in ecs_cleanup
assert "cleanup_ecs_services_response.json.get('items', [])" in ecs_cleanup
assert "rejectattr('type', 'equalto', 'DOCKER')" in ecs_cleanup
assert "selectattr('type', 'equalto', 'DOCKER')" in ecs_cleanup
assert ecs_cleanup.index("Abort active ECS cluster commands before direct deletion") < ecs_cleanup.index(
    "Delete ECS cluster via API"
)
assert ecs_cleanup.index("Delete incomplete ECS services without stop commands") < ecs_cleanup.index(
    "Delete ECS cluster via API"
)
assert "status_code: [200, 301, 302, 303]" in cleanup_endpoint
assert "cleanup_cm_api_probe.location | urlsplit('scheme') == 'https'" in cleanup_endpoint
assert "cleanup_cm_api_probe.location | urlsplit('hostname') == cm_krb_api_url | urlsplit('hostname')" in cleanup_endpoint
assert "cleanup_cm_api_probe.location | urlsplit('port') | int == cm_https_port" in cleanup_endpoint
assert "regex_replace('/clusters/?$', '')" in cleanup_endpoint
assert cleanup_endpoint.index("Validate CM cleanup HTTPS redirect") < cleanup_endpoint.index(
    "Adopt validated CM cleanup HTTPS endpoint"
)

print("OK: cleanup verifies and adopts only the expected CM HTTPS endpoint")
PY
