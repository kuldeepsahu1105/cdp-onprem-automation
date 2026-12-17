#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
TASKS="$REPO_ROOT/ansible-playbooks/roles/cdh_base_cluster/tasks/repair_hive_servicemonitor_canary.yml"

python3 - "$TASKS" <<'PY'
from copy import deepcopy
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread

import yaml

source_tasks = yaml.safe_load(Path(sys.argv[1]).read_text())
polls = [task for task in source_tasks if "until" in task]


def metastore(summary):
    checks = [] if summary is None else [
        {"name": "HIVEMETASTORE_CANARY_HEALTH", "summary": summary}
    ]
    return {"name": "hms", "type": "HIVEMETASTORE", "healthChecks": checks}


cases = [
    ("healthy", {"status": 200, "json": {"items": [metastore("GOOD")]}}, True),
    ("unhealthy", {"status": 200, "json": {"items": [metastore("BAD")]}}, False),
    ("pending", {"status": 200, "json": {"items": [metastore("CONCERNING")]}}, False),
    ("missing canary", {"status": 200, "json": {"items": [metastore(None)]}}, False),
    ("mixed roles", {"status": 200, "json": {"items": [
        metastore("GOOD"), metastore(None)
    ]}}, False),
    ("no roles", {"status": 200, "json": {"items": []}}, False),
    ("HTTP failure", {"status": 503}, False),
]
responses = {}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        sequence = responses[self.path]
        response = sequence.pop(0) if len(sequence) > 1 else sequence[0]
        self.send_response(response["status"])
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps(response.get("json", {})).encode())

    def log_message(self, *args):
        pass


server = HTTPServer(("127.0.0.1", 0), Handler)
test_tasks = []
for index, poll in enumerate(polls):
    poll_cases = [
        (label, [response], expected) for label, response, expected in cases
    ] + [("becomes healthy", [cases[1][1], cases[0][1]], True)]
    for case_index, (label, sequence, expected) in enumerate(poll_cases):
        path = f"/{index}/{case_index}"
        responses[path] = deepcopy(sequence)
        test_poll = deepcopy(poll)
        test_poll.pop("when", None)
        # Expose retry exhaustion instead of deferring failure to the repair gate.
        test_poll.pop("failed_when", None)
        test_poll.update({
            "ansible.builtin.uri": {
                "url": f"http://127.0.0.1:{server.server_port}{path}",
            },
            "name": f"{poll['register']}: {label}",
            "delegate_to": "localhost",
            "retries": 1,
            "delay": 0,
            "ignore_errors": True,
        })
        assertions = [f"({poll['register']} is success) == {expected}"]
        if len(sequence) > 1:
            assertions.append(f"{poll['register']}.attempts == 2")
        test_tasks.extend([
            test_poll,
            {
                "name": f"Check {label} health gate",
                "ansible.builtin.assert": {"that": assertions},
            },
        ])

thread = Thread(target=server.serve_forever)
thread.start()
try:
    with TemporaryDirectory(prefix="hive-canary-test-") as directory:
        playbook = Path(directory) / "test.yml"
        playbook.write_text(yaml.safe_dump([{
            "hosts": "localhost",
            "connection": "local",
            "gather_facts": False,
            "vars": {"ansible_python_interpreter": sys.executable},
            "tasks": test_tasks,
        }]))
        result = subprocess.run(
            ["ansible-playbook", "-i", "localhost,", str(playbook)],
            capture_output=True, text=True,
        )
        output = result.stdout + result.stderr
        if result.returncode or "WARNING" in output:
            print(output, file=sys.stderr)
            sys.exit(1)
finally:
    server.shutdown()
    thread.join()
    server.server_close()

print("OK: both Hive canary polls enforce health without conditional warnings")
PY
