#!/usr/bin/env bash
# Quick regression for CDP_ACCESS_URLS extraction from Ansible JSON debug output.
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
PY="${REPO_ROOT}/jenkins/scripts/extract-ansible-access-urls.py"
BUILD="${REPO_ROOT}/jenkins/scripts/build-access-urls.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat >"$TMP/phase.log" <<'EOF'
TASK [Print CDP access URLs for pipeline log and email collectors] ***
ok: [localhost] => {
    "msg": "========== CDP_ACCESS_URLS_BEGIN ==========\nDeployment portal access profile: public (aws)\n  Portal:    http://10.0.0.1:81/\n========== CDP_ACCESS_URLS_END =========="
}
EOF

out="$(python3 "$PY" "$TMP/phase.log")"
grep -q 'CDP_ACCESS_URLS_BEGIN' <<<"$out"
grep -q 'http://10.0.0.1:81/' <<<"$out"
grep -qv '\\n' <<<"$out"
grep -qv '"msg"' <<<"$out"

fixture="$TMP/repo"
mkdir -p "$fixture/ansible-playbooks/group_vars" "$fixture/jenkins/artifacts"
cat >"$fixture/ansible-playbooks/group_vars/all.yml" <<'EOF'
deployment_portal_enabled: true
caddy_vhost_enabled: false
caddy_vhost_public_base: ""
caddy_vhost_dns_mode: classic_nipio
monitoring_stack_enabled: true
ipaserver_domain: cldr.internal.arpa
EOF
cat >"$fixture/inventory.ini" <<'EOF'
[ipaserver]
ipa-node ansible_host=203.0.113.10 private_ip=10.0.0.10 cldr_hostname=ipaserver

[cldr-mngr]
cm-node ansible_host=203.0.113.20 private_ip=10.0.0.20 cldr_hostname=cldr-mngr
EOF

REPO_ROOT="$fixture" \
OUT_DIR="$fixture/jenkins/artifacts" \
INVENTORY="$fixture/inventory.ini" \
bash "$BUILD" >/dev/null
urls="$fixture/jenkins/artifacts/access-urls.txt"
grep -q 'Portal:.*http://203.0.113.10:81/' "$urls"
grep -q 'Grafana:.*http://203.0.113.10:3000/' "$urls"
grep -q 'Prometheus:.*http://203.0.113.10:9090/' "$urls"
grep -q 'cAdvisor:.*http://203.0.113.10:8089/' "$urls"
grep -q 'Caddy paths: http://203.0.113.10:81/grafana/' "$urls"
grep -q -- '--- Caddy: disabled' "$urls"
grep -qv 'cloudera-labs.com' "$urls"

printf 'test-extract-ansible-access-urls: ok\n'
