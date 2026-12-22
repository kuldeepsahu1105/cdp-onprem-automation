#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tasks="${repo_root}/ansible-playbooks/roles/cm_install/tasks/restart_postgresql.yml"

python3 - "$tasks" <<'PY'
from pathlib import Path
import sys
import yaml

tasks = yaml.safe_load(Path(sys.argv[1]).read_text())
by_name = {task.get("name"): task for task in tasks}

probe = by_name[
    "Check if Cloudera Manager Server is running before PostgreSQL restart"
]
assert probe["failed_when"] is False
assert probe["changed_when"] is False

restart = by_name[
    "Restart Cloudera Manager after PostgreSQL restart (refresh DB connections)"
]
wait = by_name["Wait for Cloudera Manager Server after PostgreSQL restart"]
for task in (restart, wait):
    assert "cm_active_before_pg_restart is defined" in task["when"]
    assert "cm_active_before_pg_restart.rc | int == 0" in task["when"]

print("OK: inactive or absent CM does not block a fresh PostgreSQL restart")
PY
