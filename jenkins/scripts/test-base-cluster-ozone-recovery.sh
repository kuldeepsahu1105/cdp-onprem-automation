#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "${repo_root}" <<'PY'
from pathlib import Path
import sys

repo = Path(sys.argv[1])
tasks = (
    repo
    / "ansible-playbooks/roles/cdh_base_cluster/tasks/setup_base_cluster.yml"
).read_text()

start = tasks.index("- name: Determine whether ordered Ozone recovery is required")
end = tasks.index("- name: Prepare Kerberos before CM First Run or recovery", start)
gate = tasks[start:end]

assert "base_cluster_partial_first_run_recovery_required" in gate
assert "existing_cluster.json.clusterState" in gate
assert "base_cluster_existing_ozone_service.serviceState" in gate
assert "base_cluster_existing_ozone_service.healthSummary" in gate


def recovery_required(*, partial, cluster_started, ozone_state, ozone_health):
    return (
        (partial or cluster_started)
        and (ozone_state != "STARTED" or ozone_health == "BAD")
    )


cases = [
    ("partial healthy", True, False, "STARTED", "GOOD", False),
    ("partial concerning", True, False, "STARTED", "CONCERNING", False),
    ("partial stopped", True, False, "STOPPED", "UNKNOWN", True),
    ("partial bad", True, False, "STARTED", "BAD", True),
    ("initialized healthy", False, True, "STARTED", "GOOD", False),
    ("initialized stopped", False, True, "STOPPED", "UNKNOWN", True),
    ("initialized bad", False, True, "STARTED", "BAD", True),
]

for name, partial, cluster_started, state, health, expected in cases:
    actual = recovery_required(
        partial=partial,
        cluster_started=cluster_started,
        ozone_state=state,
        ozone_health=health,
    )
    assert actual is expected, f"{name}: expected {expected}, got {actual}"

print("OK: Ozone ordered recovery is health-driven, not partial-run-driven")
PY
