#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
RESOLVER="$REPO_ROOT/scripts/lib/resolve_ecs_coredns_resources.py"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

cat >"$TMP_ROOT/resources.json" <<'JSON'
{
  "items": [
    {
      "kind": "ConfigMap",
      "metadata": {"name": "rke2-coredns-custom"},
      "data": {"Corefile": ".:53 { forward . /etc/resolv.conf }"}
    },
    {
      "kind": "Deployment",
      "metadata": {"name": "rke2-coredns-server"},
      "spec": {
        "template": {
          "metadata": {"labels": {"k8s-app": "kube-dns", "app": "dns"}},
          "spec": {
            "volumes": [
              {"name": "config-volume", "configMap": {"name": "rke2-coredns-custom"}}
            ]
          }
        }
      }
    },
    {
      "kind": "Service",
      "metadata": {"name": "rke2-coredns-service"},
      "spec": {"selector": {"k8s-app": "kube-dns"}}
    },
    {
      "kind": "ConfigMap",
      "metadata": {"name": "unrelated"},
      "data": {"value": "not CoreDNS"}
    }
  ]
}
JSON

cat >"$TMP_ROOT/kubectl" <<EOF
#!/usr/bin/env bash
cat "$TMP_ROOT/resources.json"
EOF
chmod +x "$TMP_ROOT/kubectl"

output="$(
  python3 "$RESOLVER" \
    --kubectl "$TMP_ROOT/kubectl" \
    --kubeconfig /tmp/test-kubeconfig \
    --namespace kube-system \
    --preferred-configmap rke2-coredns-rke2-coredns \
    --preferred-deployment rke2-coredns-rke2-coredns \
    --preferred-service rke2-coredns-rke2-coredns
)"

python3 - "$output" <<'PY'
import json
import sys

result = json.loads(sys.argv[1])
assert result == {
    "configmap": "rke2-coredns-custom",
    "deployment": "rke2-coredns-server",
    "service": "rke2-coredns-service",
}
PY

echo "OK: ECS CoreDNS resources are discovered from installed topology"
