# Detailed Operations Guide

Detailed controller, networking, deployment, recovery, and troubleshooting
guide for Cloudera Private Cloud. For the concise deployment path, start with
[RUNBOOK.md](RUNBOOK.md). For accepted values and effects of every
operator-facing setting, use [CONFIGURATION.md](CONFIGURATION.md).

All commands assume you are in the `ansible-playbooks/` directory:

```bash
cd ansible-playbooks
```

## Table of contents

- [Prerequisites](#prerequisites)
- [Control node and OS support](#control-node-and-os-support)
- [Scenario A: AWS with FreeIPA](#scenario-a--aws-deployment-with-freeipa)
- [Scenario B: bare metal](#scenario-b--bare-metal-deployment)
- [Scenario C: macOS control node](#scenario-c--macos-control-node-wrapper-scripts)
- [Greenfield Jenkins validation](#e2e-validation-checklist-greenfield-jenkins)
- [Portal service catalog](#portal-service-catalog-and-operator-screenshots)
- [Cleanup runbook](#cleanup-runbook)
- [Troubleshooting](#troubleshooting)
- [Playbook order quick reference](#quick-reference--playbook-order)

## Prerequisites

1. **Ansible collections** — any of these (same `requirements.yml`, idempotent):

| How you run | Collections |
|-------------|-------------|
| **`./pvc_setup.sh`** or repo **`clone_and_run_pvc_automation.sh`** | Installed automatically at start |
| **Jenkins** `run-ansible.sh` | Same as `pvc_setup.sh` per stage (skip when already installed) |
| **Single playbook** | `./run-playbook.sh 10_setup_deployment_portal.yml` **or** `ansible-playbook …` (each playbook imports `ensure_collections.yml`) **or** once manually: `ansible-galaxy collection install -r requirements.yml` |

2. Prepare `inventory.ini` with your hosts (see [REFERENCE.md](REFERENCE.md#inventory-groups)).
3. Run `vi config.yml` for deployment choices and complete the
   [operator editing checklist](CONFIGURATION.md#operator-editing-checklist).
   Keep `group_vars/all.yml` as the defaults reference and passwords in protected
   extra vars/Vault, not tracked YAML.
4. Place `license.txt` and an SSH private key in `ansible-playbooks/` (or use `~/.ssh/id_rsa`):
   - `*.pem` (e.g. `sshkey.pem` copied from Terraform output)
   - `id_rsa` in `ansible-playbooks/`
   - `~/.ssh/id_rsa` on the control machine
   - Or set `ANSIBLE_PRIVATE_KEY=/path/to/key` before running the wrapper

5. **CM archive credentials** (phase 3 only) — use **one** of:
   - `*info.txt` in `ansible-playbooks/` with `login:` and `password:` lines
   - `CM_INFO_FILE=/path/to/info.txt`
   - `CM_REPO_USERNAME` + `CM_REPO_PASSWORD` environment variables
   - `cm_repo_username` / `cm_repo_password` in protected Vault/extra vars

   If an info file or env vars are set, the wrapper passes them as Ansible extra vars; you do **not** also need credentials in `all.yml` or manual `-e` flags.
   Direct `ansible-playbook` and `run-playbook.sh` do not translate the wrapper's
   archive environment variables: use `-e @/secure/path/deployment-secrets.vault.yml`
   and Vault password input. For direct SSH use `--private-key /secure/path/key`
   or `ansible_ssh_private_key_file`, not just the wrapper's `ANSIBLE_PRIVATE_KEY`.

## Control node and OS support

The wrappers and playbooks support:

| Control node | How to run |
|---|---|
| Mac laptop (remote) | `brew install ansible jq`; run from repo root or `ansible-playbooks/` |
| RHEL / Ubuntu laptop (remote) | Install `ansible`, `jq`; run `./clone_and_run_pvc_automation.sh` or `cd ansible-playbooks && ./pvc_setup.sh` |
| Cluster node (`cldr-mngr`, `ipaserver`) | `CONTROL_MODE=local DEPLOY_PHASE=all ./pvc_setup.sh` from `ansible-playbooks/` (uses `~/.ssh/id_rsa` if no PEM in cwd) |

### Control-plane reachability (Jenkins vs VPN / bare metal)

Ansible must pick **public** vs **VPC-private** addresses for CM API `uri` probes and for which portal URLs are required during verify:

| Control node | Typical profile | What to set |
|---|---|---|
| **Jenkins** (or any host **outside** the VPC, no route to `10.x` / `172.31.x`) | `public` | Automatic: `run-ansible.sh` sets `ANSIBLE_CONTROL_VIA_JENKINS=1` and `jenkins_override.yml` sets `ansible_control_reachability: public`. CM API uses `ansible_host` (public IP), not `private_ip`; discovery delegates to `cldr-mngr` at `127.0.0.1`. Portal verify skips VPC-only URL hard-fails. |
| **Bare metal / VPN runner** (targets only on private net, no public IP on hosts) | `private` | Default `auto` probes CM `private_ip` vs public from the controller; prefers private when reachable. Or set `ansible_control_reachability: private` / `deployment_portal_access_profile: private`. |
| **`CONTROL_MODE=local` on `cldr-mngr`** | `private` (CM API still `127.0.0.1` on-manager) | `CONTROL_MODE=local` — do **not** break standalone runs on the CM host. |

Override in `group_vars/all.yml` or Jenkins `ANSIBLE_GROUP_VARS_YAML`: `ansible_control_reachability: public|private|auto`. Legacy keys `ansible_controller_outside_vpc` and `cm_api_prefer_private_ip` remain supported.

**`ansible_control_reachability` only picks the CM API / portal-verify address — it never changes SSH.** SSH always connects to inventory `ansible_host` (`common_tasks/resolve_cm_connect_host.yml` and `detect_ansible_control_reachability.yml` set separate facts — `cm_connect_host`, `cm_api_client_host` — used only for `uri`/`wait_for` CM checks). `ansible_host` must itself be an address the control node can reach:

- **Cloud / Terraform inventory:** `generate_inventory.sh` and Jenkins regeneration use public `ansible_host` values.
- **Scenario B — bare metal** (below): `ansible_host` and `private_ip` are intentionally the **same** private address, because the control node is expected to be co-located on that network (`CONTROL_MODE=local` on `cldr-mngr`, or a VPN/bastion runner with real routing to `10.x`/`172.16-31.x`/`192.168.x`). Running this style of inventory from Jenkins or a laptop **outside** that network cannot work — there is no public address recorded to fall back to.

The CM server restart helper is the sole exception: when Jenkins is marked outside the VPC and IPAServer is present, that helper creates a temporary in-memory target for the CM private IP through IPAServer. This handles public HTTP and SSH reaching different machines without changing the generated inventory or any pre-TLS connection behavior.

`00_setup_ssh_preqs.yml` (first play of every phase that touches real hosts) and `10_setup_deployment_portal.yml`, `32_setup_monitoring_stack.yml`, `35_refresh_deployment_portal.yml` (localhost pre-play, after `resolve_deployment_portal_host.yml`) import `common_tasks/validate_ansible_ssh_reachability.yml` to catch this fast: it probes any VPC-private-looking `ansible_host` in the target group and fails with an actionable message when the controller cannot reach it, instead of hanging on an SSH connection timeout. Options:

- `ansible_ssh_reachability_skip: true` — bypass the check on a controller with genuine private routing (bare metal / VPN / `CONTROL_MODE=local`).
- Add an SSH bastion/ProxyJump instead of exposing a public IP: set `ansible_ssh_common_args: "-o StrictHostKeyChecking=no -o ProxyCommand='ssh -W %h:%p -q bastion-user@<bastion-host>'"` (or `ANSIBLE_SSH_COMMON_ARGS` env var) in `group_vars/all.yml` — the existing `ansible_ssh_common_args` key (see top of that file) already carries `-o StrictHostKeyChecking=no`; append `ProxyCommand`/`ProxyJump` there rather than introducing a new variable.
- Regenerate a Cloud/Terraform-style inventory (public `ansible_host`) when you need Jenkins/laptop access to a deployment that currently only has private addresses recorded.

### Running from any controller (Jenkins, EC2, bare metal, laptop)

This repo's Ansible layer is controller-agnostic by design (`AGENTS.md` "Standalone-first changes") — the same playbooks run unmodified from Jenkins, a standalone EC2 box, an on-prem bare-metal box, or a laptop. What changes between controllers is **which vars/env you set**, not the playbooks. Use this matrix to pick the right settings before running against RHEL or Ubuntu targets:

| Controller | Route to target `10.x`/`172.16-31.x`/`192.168.x`? | `ansible_host` in inventory | `ansible_control_reachability` | Notes |
|---|---|---|---|---|
| **Jenkins agent** (this repo's pipeline) | No (assumed) | Public IP/EIP for every host | `public` for controller-originated HTTP checks | Inventory is regenerated from Terraform before Ansible. |
| **External EC2** (separate box in/out of the target VPC, no Jenkins) | Depends on VPC peering / same VPC | Public IP if outside the VPC; private IP only if it has real routing (same VPC/subnet or VPC peering + SG) | `auto` (probes both) or set explicitly | Export `ANSIBLE_CONTROL_REMOTE=1` if `auto` misdetects (no `BUILD_NUMBER`/`CI` env hints present) and the box is genuinely outside the VPC. |
| **Bare metal** (on-prem box with real private routing to targets) | Yes | Private IP (matches `private_ip`, per Scenario B) | `private` or `auto` | Set `deployment_environment: baremetal`. If bare metal box is *not* co-located (separate private network, no route), use ProxyJump/bastion instead of trying to reach `10.x` directly. |
| **Mac laptop** | No (typical home/office network) | Public IP/EIP | `public` (or `auto`) | `brew install ansible jq`; run from repo root or `ansible-playbooks/`. See Scenario C below. |
| **Windows laptop** | No (typical) | Public IP/EIP | `public` (or `auto`) | Wrappers use `#!/usr/bin/env bash` — run them from **WSL2** (Ubuntu app from Microsoft Store), not native `cmd`/PowerShell. Inside WSL2: `sudo apt update && sudo apt install -y ansible jq openssh-client`, then treat it exactly like an Ubuntu laptop controller. Keep the SSH private key inside the WSL2 filesystem (or `chmod 600` a Windows-mounted copy) — Windows ACLs on `/mnt/c/...` often make `ssh`/Ansible reject the key's permissions. |
| **RHEL/Ubuntu laptop or workstation** | No (typical) | Public IP/EIP | `public` (or `auto`) | Install `ansible`, `jq` via the distro package manager; run `./clone_and_run_pvc_automation.sh` or `cd ansible-playbooks && ./pvc_setup.sh`. |
| **`CONTROL_MODE=local` on `cldr-mngr`** | Yes (is the target) | Private IP (loopback-reachable) | `private` (CM API stays `127.0.0.1` on-manager) | `CONTROL_MODE=local DEPLOY_PHASE=all ./pvc_setup.sh` from `ansible-playbooks/`; uses `~/.ssh/id_rsa` if no PEM in cwd. |

**When to set what:**

- **Inventory `ansible_host` rule:** if the controller has no real network route to the target's private subnet, `ansible_host` must be the target's **public** address (or a bastion/ProxyJump must be configured). This is independent of `ansible_control_reachability`, which only affects CM API/portal-verify probing — see the callout above. Regenerate with `generate_inventory.sh` / `regenerate-inventory-from-terraform.sh` for public-IP inventories; hand-edit only for bare metal (Scenario B) where `ansible_host == private_ip` is intentional.
- **`ANSIBLE_PRIVATE_KEY`:** set before any standalone run so `ansible-playbook --private-key` and Ansible facts resolve the same key: `export ANSIBLE_PRIVATE_KEY=/path/to/key.pem` (or drop `*.pem`/`id_rsa` into `ansible-playbooks/`, or rely on `~/.ssh/id_rsa`). Wrappers (`pvc_setup.sh`, `clone_and_run_pvc_automation.sh`, Jenkins `run-ansible.sh`) resolve the same env var — see `jenkins/scripts/resolve-ansible-ssh-key.sh`.
- **`ansible_ssh_reachability_skip`:** set `true` only when the controller has genuine private routing to the target subnet that the automatic probe cannot detect (rare — most bare-metal/VPN cases are handled by the `auto`/`private` control-mode heuristics already). From Jenkins, pass it via `ANSIBLE_EXTRA_VARS='ansible_ssh_reachability_skip=true'` (see below) rather than editing `group_vars/all.yml`, so it stays a per-run override.
- **CM Postgres `psql` host (`postgres_ensure_cm_db_psql_host`):** plays **24** / **29** run all `psql` / `wait_for` on `postgres_inventory_host` (never on the controller). Auto resolution is in `resolve_postgres_ensure_cm_db_psql_host.yml` (`postgres_ensure_cm_db_psql_host_effective`):

| Controller profile | Auto `psql -h` on DB host | When to pass `-e postgres_ensure_cm_db_psql_host=…` |
|---|---|---|
| **Any** (external Jenkins, in-VPC, laptop) | `postgres_host_fqdn`, else DB `private_ip`, else `ansible_host` — same as CM JDBC | Optional override when auto pick is wrong (e.g. DNS not ready: `-e postgres_ensure_cm_db_psql_host=<private-ip>`). |

**Why not `127.0.0.1`:** an earlier auto path used loopback when `ansible_control_reach_public_only` was true (external controller). That assumed PostgreSQL listens on localhost; many deployments set `listen_addresses` to the VPC IP or FQDN only (e.g. `172.31.x.x`), so delegated `psql -h 127.0.0.1` failed even though CM JDBC to `postgres_host_fqdn` worked. Controller reachability affects SSH and CM API probing only — delegated `psql` always runs on the DB host and must use an address Postgres actually binds.

CM JDBC and Reports Manager probes still use `postgres_host_fqdn` regardless of this delegated `psql` target.
- **Windows/Mac notes (WSL):** both need a POSIX shell (`bash`) — macOS ships one; Windows needs WSL2. Docker/container-based portal steps run inside the ops **target host** (Linux EC2/bare metal), not the controller, so Windows/Mac controllers only need `ansible`, `jq`, `ssh`, and (for Terraform flows) the AWS CLI — no Docker required locally.
- **Jenkins `ANSIBLE_EXTRA_VARS` for reachability overrides:** `run-ansible.sh` → `scripts/lib/ansible_env.sh` (`ansible_extra_args()`) turns space-separated `key=value` pairs into `-e key=value` flags appended to every `ansible-playbook` invocation for that Jenkins run. Example, when a bare-metal/VPN Jenkins agent has real routing and the probe still misfires:

  ```bash
  export ANSIBLE_EXTRA_VARS='ansible_ssh_reachability_skip=true'
  ```

  Combine multiple overrides space-separated: `ANSIBLE_EXTRA_VARS='ansible_ssh_reachability_skip=true ansible_control_reachability=private'`.

### Hive Metastore canary parent/child classloader conflict

Playbook `31_setup_base_cluster.yml` now waits for
`HIVEMETASTORE_CANARY_HEALTH=GOOD`; an HMS process that is merely running does
not pass. When the canary remains non-GOOD after its startup grace period,
automation first restarts Cloudera Management Service so Service Monitor reloads
the Hive client configuration changed during HMS/Iceberg reconciliation. Set
`base_cluster_restart_cms_for_hive_canary: false` only when an operator will
manage that restart separately.

#### Affected deployment and root cause

This issue was reproduced with:

- Cloudera Manager package version `7.13.4.0-85463537.el9`
- Runtime `7.3.4.1-1`, active parcel
  `CDH-7.3.4-1.cdh7.3.4.p1.85851699`
- CM top-level Hive compatibility jars at internal version
  `3.1.3000.7.3.4.0-100`
- OpenJDK 17 in the original 7.3.4 diagnosis; the same failure is reproduced
  with OpenJDK 21 on Runtime 7.3.5

`/opt/cloudera/cm/lib/*` is the parent application classpath shared by CMS
roles. Service Monitor creates a `CDHUrlClassLoader` for the version-matched
Runtime client using the CM Runtime bootstrap and active parcel client jars.
Package-owned top-level links for `hive-common` and
`hive-standalone-metastore` caused parent-first loading to split Hive and
Hadoop classes between those two classloaders. Java 17 and Java 21 reject the
split `HiveConf` nest with
`IllegalAccessError`; after only `hive-common` was excluded,
`HiveMetaStoreClient` still loaded from the parent and failed with:

```text
NoClassDefFoundError: org/apache/hadoop/conf/Configuration
Caused by: ClassNotFoundException: org.apache.hadoop.conf.Configuration
```

The HMS process and metastore database were healthy. Adding Hadoop jars to
`/opt/cloudera/cm/lib` or `MGMT_AUX_PATH` is not a fix: Service Monitor and
Reports Manager reject Hadoop jars on their launch classpaths.

#### Preventive reconciliation and recovery

The reconciliation is not limited to those version strings. Immediately after
the CM packages are installed, before CM or Service Monitor starts, automation
discovers package-owned top-level symlinks that provide `HiveConf.class` and
`HiveMetaStoreClient.class`. CM 7.13.5 installs these providers as regular
`cloudera-manager-daemons` package files; older releases may use symlinks. It
renames a provider only when a matching provider exists in the CM Runtime
bootstrap or active CDH parcel, or when CM's versioned
`cdh7-hive-client-*-shaded.jar` confirms the Runtime Hive client bridge.
Manager-only CM hosts are not required to have an activated
`/opt/cloudera/parcels/CDH` directory. Playbook **31** repeats the check before
its CMS restart decision, restarts CMS when a restored link changes, and still
requires a fresh `HIVEMETASTORE_CANARY_HEALTH=GOOD` result.
Reruns recognize both the automation suffix and the manual suffixes below; if
package reinstallation restores an active duplicate link, automation removes
that duplicate while preserving the disabled rollback link.

When base-cluster convergence must repair HDFS directories such as `/tmp`, the
Kerberos fallback selects an active HDFS role process directory before using a
stale generated directory. If its Hadoop XML config references a credential
provider, the command imports `HADOOP_CREDSTORE_PASSWORD` from that same
process environment (or its generated `hadoop-env.sh`) without logging it.
Automation fails explicitly rather than attempting a JCEKS with a guessed
password.

Portal refresh preserves the last successfully collected Prometheus healthy
target count when the current ops-host query is temporarily unavailable. The
dashboard labels the retained value `last known snapshot`; a later successful
refresh or same-origin browser poll replaces it and clears the stale label.

#### Manual recovery used for this deployment

On the CM server:

```bash
HIVE_PARENT=/opt/cloudera/cm/lib/hive-common-3.1.3000.7.3.4.0-100.jar
mv "$HIVE_PARENT" "${HIVE_PARENT}.disabled-hiveconf-parent"

HIVE_METASTORE_PARENT=/opt/cloudera/cm/lib/hive-standalone-metastore-3.1.3000.7.3.4.0-100.jar
mv "$HIVE_METASTORE_PARENT" \
  "${HIVE_METASTORE_PARENT}.disabled-hivemetastore-parent"
```

Restart **Service Monitor** from **Clusters > Cloudera Management Service**,
wait for a new canary timestamp, and require **Hive Metastore Canary: Good**.
Also confirm Host Monitor and Reports Manager remain running.

Rollback:

```bash
HIVE_PARENT=/opt/cloudera/cm/lib/hive-common-3.1.3000.7.3.4.0-100.jar
mv "${HIVE_PARENT}.disabled-hiveconf-parent" "$HIVE_PARENT"

HIVE_METASTORE_PARENT=/opt/cloudera/cm/lib/hive-standalone-metastore-3.1.3000.7.3.4.0-100.jar
mv "${HIVE_METASTORE_PARENT}.disabled-hivemetastore-parent" \
  "$HIVE_METASTORE_PARENT"
```

Restarting only Hive Metastore does not reload Service Monitor's client
classes. Do not disable the canary.

### Iceberg REST catalog stops traffic when metering is absent

When HMS logs show both local metering health endpoints on ports `50051` and
`50052` refusing connections followed by `MeteringHealthWatcher ... stopping
catalog traffic`, the core HMS Thrift service can remain healthy while the
embedded Iceberg REST catalog rejects requests. The required cluster service is
`METERINGV2`, with one `METERINGV2_SERVER` role colocated with HMS on the base
master. Playbook `31_setup_base_cluster.yml` creates this topology for fresh
clusters and adds it safely to existing clusters.

Manual CM UI recovery: use **Add Service** to add **Metering V2**, place its
**Metering V2 Server** role on the HMS/base-master host, then start the service
and restart Hive. Confirm that one of ports `50051` or `50052` is listening and
that HMS no longer logs `stopping catalog traffic`.

### Service URL verification (portal stack + Cloudera Manager)

Printed URLs live in `CDP_ACCESS_URLS_*` / `jenkins/artifacts/access-urls.txt`.

**Cloudera Manager (`25_verify_cm.yml`):**

- **Play order (license before Auto-TLS):** **`25_verify_cm.yml`** and **`26_setup_cm_license.yml`** run while CM is still on **HTTP `:7180`**. **`27_setup_cm_autotls.yml`** (generateCmca) runs later in **`CM_TLS_KRB_LDAP`** / `cm_tls`. Until Auto-TLS is applied, CM REST probes and parcel-repo `GET/PUT /cm/config` use **`http://<reachable-host>:7180`** (`cm_api_use_https: false` by default in `group_vars/all.yml`). After Auto-TLS, **`realign_cm_api_url_after_autotls_restart.yml`** sets **`cm_api_use_https`** / **`cm_autotls_complete`** and the API base moves to **`:7183`**. Re-verify HTTPS-only CM with `-e cm_api_use_https=true` or `-e cm_autotls_complete=true`.
- **TLS status line:** After `set_cm_api_url.yml`, the play imports `fetch_cm_autotls_api_state.yml` → `print_cm_tls_status.yml` (same as `27_setup_cm_autotls.yml` / `print_cm_urls.yml`). Console shows `CM TLS: https|http|auto_tls (7183 active|http 7180)` and **Auto-TLS configured in CM** from `/cm/config` — not the old `Auto-TLS is enabled: False (API http:7180)` probe-only message when HTTPS UI works.
- **Play 25 does not wait on `:7183`:** Playbook **25** does not import **`wait_for_cm_scm_https_listen.yml`** (no multi-minute block when only **:7180** is up). **`set_cm_api_url.yml`** probes **`/api/version`** on the selected transport. Optional **`cm_verify_wait_scm_https_port: true`** applies only when **`cm_autotls_complete`** or **`cm_api_use_https`** with **`cm_protocol: https`** — not when CM config merely reports Auto-TLS enabled before scm-server listens on **:7183**. Before play **27**, discovery tries **HTTP :7180 first** (`cm_api_probe_https_first: false`).
- **Redundant checks:** Playbooks **24** / **27** / **29** may already wait on CM API or systemd; **`25_verify_cm.yml`** is the single gate for `/cm/version`, CMS summary, clusters list, and `verify_cm_tiered_urls.yml`. Set `cm_verify_skip_redundant_systemd_details: false` to restore full `systemctl status` dump; default **true** skips it when API auth succeeded.
- **Required (manager-local):** HTTP/HTTPS UI on `cldr-mngr` via `probe_cm_manager_ui_http.yml` (private IP / `ansible_host` / FQDN, then loopback) and HTTPS UI when `cm_api_https_active` — **fails** the play if CM is down. CM API setup (`set_cm_api_url.yml`) prints `cm_api_url` and probes from Jenkins with delegation per `#57`.
- **External from controller:** Only when `deployment_portal_enabled: false` **and** `deployment_portal_verify_tier_b_enabled: true` (default **false**). With the portal stack enabled, Tier **B** from `10_setup` / `35_refresh` covers portal/monitoring/IPA/ECS milestones only — **not** CM (CM external checks run in `25_verify_cm.yml` when enabled there).

**Portal / monitoring / IPA / ECS** use the tier labels below on the ops host and Ansible controller:

| Tier | Where it runs | What it checks | On failure |
|---|---|---|---|
| **A (required)** | **Ops host** (`ipaserver`): `http://127.0.0.1:<deployment_portal_http_port>/`, Caddy **Host** vhosts scoped by **`deployment_portal_verify_milestones`** (bootstrap **portal** + **ipa**; **monitoring** / **ecs** / **pgadmin** when listed). **`cm` / `cm_tls` are stripped** — CM UI is verified in `25_verify_cm.yml` only | Local service health | **Fail** the play for milestones in the active list |
| **B (external)** | Ansible **controller** when `ansible_control_reachability_effective` is **`public`** | HTTP GET printed **external** URLs for portal stack services (portal/pgAdmin/Grafana Caddy vhosts, IPA, ECS console) via `verify_service_urls_from_controller.yml` — **not CM** | **`deployment_external_url_verify`** (default **`warn`**) or per-service overrides — `warn`, `fail`, or `skip` |

**When portal verify runs:** After `10_setup_deployment_portal.yml` / `35_refresh_deployment_portal.yml` (`verify_deployment_portal_caddy.yml`). Jenkins **PORTAL** reruns get optional Tier **B** warns for printed URLs when security groups allow; manager-local portal/CM checks are separate as above.

### Portal URL verify milestones (by deploy stage)

| Stage / trigger | `deployment_portal_verify_milestones` (cumulative) | Tier **A** Caddy vhosts / host checks | Tier **B** (controller, when public reach) |
|---|---|---|---|
| **PORTAL** (`10_setup_deployment_portal.yml`) | `portal`, `ipa` | Portal index, portal + IPA vhosts (required when IPA in inventory); **no** pgAdmin or CM Caddy vhost probes | Portal (+ IPA when in list); **no** pgAdmin Tier **B** until milestone `pgadmin` |
| **PORTAL pgAdmin hard gate** (optional refresh) | + `pgadmin` | + pgAdmin Caddy vhost required | + pgAdmin external |
| **IDENTITY** (phase 2 refresh) | + `identity` | Same as PORTAL | + FreeIPA printed / Caddy IPA URLs |
| **CM_INSTALL** | — | — | CM `frontend_url` via `26_setup_cm_license.yml` (direct FQDN); **no** `35_refresh` |
| **CM_TLS** (phase `cm_tls`; no CM URL verify in portal refresh) | (same portal milestones as prior refresh — `pvc_setup.sh` passes `portal,ipa,identity` without `cm`/`cm_tls`) | Portal + IPA vhosts only | CM external URLs: **`25_verify_cm.yml`** |
| **CDH** (phase `cdh` refresh) | + `cdh` | (index refresh; no extra vhosts) | (no new probes) |
| **MONITORING** | + `monitoring` | + Grafana / Prometheus vhosts | + Grafana / Prometheus external |
| **ECS** | + `ecs` | (no Caddy — ECS not on portal stack) | + ECS console / gateway URLs (`console_hint`) |

`pvc_setup.sh` portal refresh milestone strings omit **`cm` / `cm_tls`** (CM verify is playbook **`25_verify_cm.yml`** after CM install). `pvc_setup.sh` runs `35_refresh` when `DEPLOYMENT_PORTAL_REFRESH=true`. Legacy `deployment_portal_verify_post_cm: true` on `35_refresh` implies **`portal`, `ipa`** when milestones are omitted; `resolve_deployment_portal_verify_milestones.yml` always strips **`cm` / `cm_tls`** if passed via `-e`.

Variables:

- `deployment_external_url_verify` — global Tier **B** mode (`warn` \| `fail` \| `skip`; default `warn`; Jenkins sets `warn`)
- `deployment_portal_external_url_verify` — legacy alias when global unset
- `deployment_cm_external_url_verify`, `deployment_grafana_external_url_verify`, … — per-service overrides
- `deployment_service_external_url_verify` — optional map `{ cm: warn, grafana: skip, … }`
- `deployment_portal_verify_milestones` — list or comma string (`portal`, `ipa`, `pgadmin`, `identity`, `cdh`, `monitoring`, `ecs`; **`cm` / `cm_tls` ignored** for portal verify); default `[]` in `group_vars`; bootstrap play sets `portal` + `ipa` (not `pgadmin` — avoids failing PORTAL on pgAdmin 502 while the container is still starting)
- `deployment_portal_url_verify_skip_vpc` — skip hard-fail on VPC-only printed URLs when control is public-only (Jenkins sets `true`)
- `ansible_control_reachability` — must be `public` (or auto → public on Jenkins) for Tier **B**

If Tier **B** warns but Tier **A** passed, open security groups for the relevant ports (**81** (`deployment_portal_http_port`), **5050**, **3000**/**9090**/**9093** (Grafana/Prometheus/Alertmanager host publish), **8089** (cAdvisor), **7180**/**7183**, etc.) from Jenkins/office CIDRs. Grep Ansible logs for `Tier B` or `CDP_ACCESS_URLS_BEGIN`; `jenkins/scripts/build-access-urls.sh` lists URLs for email.

**Docker Compose + `.env` on the ops host:** Ansible renders static `docker-compose.yml` files that reference `${VAR}` placeholders and companion **`.env`** files (from `deployment_portal_docker-compose.env.j2` and `monitoring_docker-compose.env.j2`) with bind-mount paths, published ports, images, and credentials sourced from `group_vars` / vault — secrets are not inlined in compose YAML. Deploy paths: **`{{ deployment_portal_config_dir | default('/opt/cldr-deployment-portal') }}/`** (Caddy + pgAdmin; files `docker-compose.yml`, `.env`, `Caddyfile`, `pgadmin-servers.json`) and **`{{ monitoring_config_dir | default('/opt/cldr-monitoring') }}/`** (monitoring stack). Compose v2 loads `.env` automatically from the directory of the `-f` compose file. **Migration:** existing labs keep running until the next **PORTAL** / **MONITORING** sync; the first run adds `.env`, updates compose, and `--force-recreate`s services when templates change (including password/port updates in `.env` only).

**Refresh portal and monitoring with current stable versions:** Jenkins users select **`PORTAL,MONITORING`**. Saved `ECS_DATA_SERVICES_DEPLOY_ENABLED` / `ECS_DEPLOY_*` values are ignored unless **`ECS_DATA_SERVICES`** is also selected. Standalone:

```bash
cd ansible-playbooks
ansible-playbook -i inventory.ini 10_setup_deployment_portal.yml
ansible-playbook -i inventory.ini 32_setup_monitoring_stack.yml
```

The explicit stable pins audited on **2026-12-17** are Caddy **2.11.9**, portal auth Python **3.15**, Docker Compose **5.8.1**, pgAdmin **9.20.0**, Prometheus **3.17.0**, Grafana **13.4.0**, Alertmanager **0.35.1**, cAdvisor **0.61.1**, blackbox exporter **0.30.0**, node exporter **1.13.1**, and process exporter **0.8.7**. FreeIPA server and client packages use repository-latest packages for the supported OS release rather than an unsafe cross-distribution upstream build.

A **PORTAL-only rerun** detects an already-running Grafana container or an
existing monitoring Compose file before rebuilding the index. It preserves
Grafana, Prometheus, Alertmanager, and cAdvisor quick-open tiles without
starting, stopping, or upgrading the monitoring stack; playbook **32** remains
the only owner of monitoring deployment.

**Caddy still on legacy :8088 in `docker ps`:** compose binds `0.0.0.0:${DEPLOYMENT_PORTAL_HTTP_PORT}` (repo default **81** in `.env` via `deployment_portal_http_port`). An ops host that was provisioned earlier keeps the old publish until compose is re-rendered and Caddy is recreated — `docker compose up -d` alone does not remapping ports. Fix: re-run Jenkins **PORTAL** (play 10/35 re-templates compose/`.env` and `--force-recreate caddy` when the files change) or on **ipaserver**: `cd /opt/cldr-deployment-portal && docker compose up -d --force-recreate caddy`. Confirm with `curl -sS -o /dev/null -w '%{http_code}' http://127.0.0.1:81/`.

**Monitoring host ports:** Grafana (**`monitoring_grafana_host_port`**, default **3000**), Prometheus (**9090**), Alertmanager (**9093**), cAdvisor (**8089**), and blackbox_exporter (**`monitoring_blackbox_exporter_host_port`**, default **19115**) publish on the ops host (`0.0.0.0:PORT` in `docker ps`) for direct browser and Tier **B** access. Caddy on **`deployment_portal_http_port`** (default **81**) also serves path routes (`/grafana/`, `/prometheus/`, `/alertmanager/`, `/cadvisor/`). Optional vhosts are disabled by default and use `classic_nipio` when explicitly enabled. After changing ports, re-run Jenkins **MONITORING** (play **32**) or `docker compose -f {{ monitoring_config_dir | default('/opt/cldr-monitoring') }}/docker-compose.yml up -d --force-recreate`.

With the default `caddy_vhost_enabled: false`, the same route prefixes are
used on direct container host ports: Grafana `:3000/grafana/`, Prometheus
`:9090/prometheus/`, and Alertmanager `:9093/alertmanager/`. Omitting the
prefix returns `404` by design.

```mermaid
flowchart LR
  Browser[Browser] -->|:81/grafana/| Caddy[Caddy on ops :81]
  Browser -->|:3000/grafana/| Grafana[Grafana]
  Caddy -->|preserve /grafana| Grafana
  Grafana -->|:9090/prometheus API| Prometheus[Prometheus]
  Prometheus -->|:9090/prometheus/metrics| Self[Prometheus self-scrape]
  Prometheus -->|:9093/alertmanager API| Alertmanager[Alertmanager]
  Prometheus -->|/metrics| Exporters[node/process/cAdvisor exporters]
  Prometheus -->|/probe| Blackbox[blackbox_exporter]
```

**node_exporter (host metrics):** Playbook **32** (`MONITORING_STACK_ENABLED=true ansible-playbook -i inventory.ini 32_setup_monitoring_stack.yml`) imports **`enroll_monitoring_exporters.yml`** exactly once for the dedicated MONITORING phase. Playbooks **10** and **35** never enroll exporters or manage monitoring containers. The enrollment installs `node_exporter` as a systemd service (`common_tasks/install_node_exporter.yml`) on every host in `monitoring_node_exporter_host_groups` (default: `ipaserver`, `cldr-mngr`, `base-masters`, `base-workers`, `ecs-masters`, `ecs-workers`) and appends a `node_exporter` job to `{{ monitoring_config_dir }}/prometheus.yml` with one static target per host at `<private_ip>:{{ monitoring_node_exporter_port }}` (default port **19100**). Port **19100** intentionally leaves the commonly claimed Kubernetes DaemonSet `hostPort: 9100` free on ECS nodes. Targets always use the **private IP** — the Prometheus container runs on the ops host's `deployment_portal`/`monitoring_internal` Docker bridge networks and reaches other cluster hosts over the VPC/private network, not the (possibly Jenkins-only-reachable) public IP. On each cluster host, when **firewalld** is active, playbooks open **19100/tcp** (and **19256/tcp**, **19180/tcp** for process/host cAdvisor exporters). Set `monitoring_node_exporter_enabled: false` to skip installation and drop the scrape job entirely; this does not affect `monitoring_stack_enabled` or the Docker-based Prometheus/Grafana/Alertmanager/cAdvisor stack. Verify: `systemctl status node_exporter` on any target host, then check **Status → Targets** in the Prometheus UI for `job="node_exporter"`.

**process_exporter (per-process metrics — "process advisor"):** The same playbook **32** enrollment installs a pinned systemd binary (`common_tasks/install_process_exporter.yml`) on every host in `monitoring_process_exporter_host_groups` (default: same list as `monitoring_node_exporter_host_groups`). Groups processes by cmdline regex (`monitoring_process_exporter_process_names` — `cloudera-scm-server`, `cloudera-scm-agent`, `postgres`, `java`, `docker`, `sshd`, `chronyd`, plus a catch-all grouping everything else by executable name) and exposes `namedprocess_namegroup_*` metrics on port **19256** (`monitoring_process_exporter_port`). Port **19256** leaves conventional process-exporter host port **9256** available to Kubernetes workloads. A `process_exporter` job is appended to `{{ monitoring_config_dir }}/prometheus.yml` when `deployment_portal_process_exporter_targets` is copied from the localhost facts play onto the ops host before render (see `deployment_portal_load_host_facts.yml`). Set `monitoring_process_exporter_enabled: false` to skip installation and drop the scrape job. Verify: `systemctl status process_exporter` on any target host, then check **Status → Targets** in the Prometheus UI for `job="process_exporter"`, or query `topk(10, rate(namedprocess_namegroup_cpu_seconds_total[5m]))` in the Prometheus/Grafana UI.

**Troubleshooting — Prometheus `node_exporter` targets DOWN (`connection refused` on `<private_ip>:19100`):**

| Symptom | Likely cause | Fix |
|--------|----------------|-----|
| All `node_exporter` targets DOWN; no `process_exporter` job | Prometheus synced before **`enroll_monitoring_exporters.yml`** (common when play **10** ran with `-e monitoring_stack_enabled=false` while monitoring routes were already active), or stale `prometheus.yml` | Re-run **`enroll_monitoring_exporters.yml`** via play **32**/**35**/**10** (enrollment gate: `monitoring_stack_enabled` **or** `deployment_portal_monitoring_routes_enabled`). Order: facts → enroll → sync. Confirm `/opt/cldr-monitoring/prometheus.yml` contains `job_name: process_exporter`. |
| `node_exporter` DOWN only on **ecs-**\* hosts | **MONITORING** ran before **ECS_INSTALL**; portal refresh updated scrape targets without enrolling new nodes | Re-run **MONITORING** or **35** refresh (enrolls exporters when monitoring routes are enabled) after ECS is in inventory. |
| `node_exporter` job missing entirely | `monitoring_node_exporter_enabled: false` or empty `monitoring_node_exporter_host_groups` / missing `private_ip` in inventory | Check `group_vars/all.yml` and inventory; re-run play **32** after fixing. |
| `process_exporter` job missing while `node_exporter` exists | Stale `prometheus.yml` from before process enrollment, or ops host render without `deployment_portal_process_exporter_targets` | Re-run **MONITORING** or **35** after upgrading to a build that copies process scrape facts in `deployment_portal_load_host_facts.yml`; confirm `/opt/cldr-monitoring/prometheus.yml` contains `job_name: process_exporter`. |

**cAdvisor (container-level metrics):** Two layers:

1. **Ops host (portal / monitoring Compose)** — service `cadvisor` in `monitoring_docker-compose.yml.j2` (`monitoring_cadvisor_image`, container `cldr-mon-cadvisor`). Runs whenever `monitoring_stack_enabled` (or an already-deployed stack) is true. Mounts `/`, `/var/run`, `/sys`, and `/var/lib/docker` read-only from the ops host (Caddy, pgAdmin, Prometheus, Grafana, Alertmanager, blackbox_exporter, etc.). The pinned cAdvisor release supports Docker's containerd-backed `overlayfs` image store; older `v0.49.1` emitted `failed to identify the read-write layer ID` and exposed only root-cgroup metrics on that configuration. Prometheus job **`cadvisor`** scrapes `cldr-mon-cadvisor:8080` on the Docker network (`cadvisor_scope: ops`). UI on host port **`monitoring_cadvisor_host_port`** (default **8089**) and via Caddy `/cadvisor/` or the `cadvisor.<ip>.<base>` lab vhost when `caddy_vhost_enabled` is true.

2. **ECS container hosts** — playbook **`enroll_monitoring_exporters.yml`** imports `common_tasks/install_cadvisor_host.yml`, which runs the same image as a **standalone Docker or Podman container** (`monitoring_cadvisor_host_container`, default `cldr-host-cadvisor`) on every host in **`monitoring_cadvisor_host_groups`** (default: `ecs-masters` and `ecs-workers`). Host publish port **`monitoring_cadvisor_cluster_port`** (default **19180** → container **8080**) avoids common CDP/YARN ports such as **8088**. Optional runtime paths are mounted only when present; privileged mode and `/dev/kmsg` provide cgroup visibility. On a greenfield run, MONITORING precedes ECS installation, so readiness requires cAdvisor identity plus the root cgroup (`id="/"`) rather than a named workload container that does not exist yet. Prometheus job **`cadvisor_host`** adds one static target per successfully enrolled host at `<private_ip>:19180` with `instance` and `inventory_group` labels (`cadvisor_scope: host`). Verify: `curl -s http://127.0.0.1:19180/metrics | grep 'container_cpu_usage_seconds_total.*id="/"'` on an ECS host; check Prometheus **Status → Targets** for `job="cadvisor_host"` and the Grafana **cAdvisor — Cluster Containers** dashboard. The dashboards group by both `name` and cgroup `id`, so baseline and runtime-created cgroups remain visible even when Podman/containerd does not emit a Docker-style `name` label. When both runtimes are available, enrollment adopts the runtime already running `cldr-host-cadvisor` before applying the normal Docker-first preference. This prevents a MONITORING rerun after ECS installation from starting a duplicate Docker container against the Podman-owned port.

   If ECS recovery reset iptables before a MONITORING rerun, rootful Podman's
   netavark state can retain the old cAdvisor container while its firewall
   chains are gone. A direct `podman rm -f cldr-host-cadvisor` then fails with
   `iptables: No chain/target/match by that name`. Enrollment repairs only this
   cAdvisor container: it initializes stopped metadata when necessary (or
   temporarily starts only that cAdvisor container when initialization cannot
   recover it), runs `podman network reload cldr-host-cadvisor`, removes the
   stale container, and verifies absence before recreation. It never uses the
   destructive `podman system reset`.

After the monitoring containers and Caddy routes are synchronized, playbook
32 queries Prometheus again before rendering `live-stats.json`. A successful
post-sync query replaces the pre-deploy snapshot; a failed query retains the
last known target count instead of overwriting it with unavailable data.

**Monitoring coverage — which exporter runs where (all inventory groups):**

| Inventory group | Host metrics (`node_exporter` :19100) | Process metrics (`process_exporter` :19256) | Docker/container metrics (`cAdvisor`) | HTTP/TCP uptime (`blackbox_exporter`) |
|-----------------|--------------------------------------|---------------------------------------------|---------------------------------------|----------------------------------------|
| **ipaserver** (ops / portal host) | Yes (systemd on host) | Yes | Yes — monitoring Compose **`cadvisor`** job on ops (`:8089`) | Probes run **from** blackbox on ops; targets include portal Caddy `:81`, pgAdmin/Grafana/Prometheus containers, IPA/CM/ECS URLs |
| **cldr-mngr** | Yes | Yes | No — no workload container runtime by default | CM UI `:7180`, CM API `:7183/api/version`, PostgreSQL `:5432` (TCP) |
| **base-masters** / **base-workers** | Yes | Yes | No — no workload container runtime by default | Knox gateway **TCP :8443** when `base_cluster_install_services.knox` is true (master private IP) |
| **ecs-masters** / **ecs-workers** | Yes | Yes | Yes — host Docker cAdvisor **`:19180`** (`job="cadvisor_host"`) | ECS console HTTPS when ECS is in inventory (`https://<ecs_console_host_prefix>.<ecs_app_domain>`, default `console-cdp`) |

**“All nodes”** for CPU/memory/disk/network means **`node_exporter` + `process_exporter`** on every group in `monitoring_node_exporter_host_groups` / `monitoring_process_exporter_host_groups`. Container-level metrics apply only where containers run: Compose cAdvisor on the ops host and standalone host cAdvisor on ECS masters/workers.

```mermaid
flowchart LR
  subgraph ops["ipaserver / ops host"]
    Prom[Prometheus container]
    BB[blackbox_exporter container]
    Cadv[cAdvisor container]
    NE_ops[node_exporter systemd]
  end
  subgraph cluster["VPC cluster hosts"]
    NE_cm[node_exporter on cldr-mngr]
    NE_base[node_exporter on base-masters/workers]
    NE_ecs[node_exporter on ecs-masters/workers]
    Cadv_ecs[cAdvisor Docker :19180 on ecs-*]
  end
  Prom -->|scrape :19100| NE_ops
  Prom -->|scrape :19100| NE_cm
  Prom -->|scrape :19100| NE_base
  Prom -->|scrape :19100| NE_ecs
  Prom -->|scrape :8080| Cadv
  Prom -->|scrape :19180 cadvisor_host| Cadv_ecs
  Prom -->|/probe| BB
  BB -->|HTTP/TCP| CM[cldr-mngr APIs]
  BB -->|HTTP/TCP| IPA[FreeIPA]
  BB -->|HTTP/TCP| ECS[ECS console]
```

**blackbox_exporter (HTTP/TCP probes):** Docker service `blackbox` on the ops host (`monitoring_blackbox_exporter_image`, container `cldr-mon-blackbox`, host publish **`monitoring_blackbox_exporter_host_port`** default **19115** → container **9115**). Config: `{{ monitoring_config_dir }}/blackbox.yml` (modules `http_2xx`, `http_2xx_ssl` with `insecure_skip_verify` for lab CM/ECS TLS, `tcp_connect`). Probe list is rendered in `monitoring_blackbox_probe_targets.j2` into `deployment_portal_blackbox_probe_targets` during `build_deployment_portal_facts.yml` **after** Caddy vhost URL facts exist (so lab vhost hostnames are included). Prometheus jobs `blackbox_<module>` use `/probe` with relabel to `cldr-mon-blackbox:9115`. Auto probes include: portal Caddy and path routes (`/grafana/`, `/prometheus/`, `/alertmanager/`, `/cadvisor/`); CM HTTPS API/UI and Postgres TCP on `cldr-mngr`; FreeIPA `/ipa/json`; pgAdmin/Grafana/Prometheus/**Alertmanager**/ops cAdvisor on the Docker network; Caddy vhost URLs when enabled; CDP Runtime base cluster endpoint URLs from `deployment_portal_base_cluster_portal_urls`; Knox TCP; ECS console/CDP API and optional ECS data-service URLs. Toggle auto groups with `monitoring_blackbox_probe_caddy_paths_enabled`, `monitoring_blackbox_probe_caddy_vhosts_enabled`, `monitoring_blackbox_probe_base_cluster_enabled`, and `monitoring_blackbox_probe_ecs_data_services_enabled`. Extend with `monitoring_blackbox_extra_probes` (list of `{module, target, labels}`) or disable entirely with `monitoring_blackbox_exporter_enabled: false`. Verify: Prometheus **Status → Targets** for `job=~"blackbox_.*"` and `probe_success==1`, or `curl -s "http://127.0.0.1:19115/probe?target=https://<cm-private-ip>:7183/api/version&module=http_2xx_ssl" | head` on the ops host.

**Grafana provisioning (datasources + prepopulated dashboards):** Gated by `monitoring_grafana_provisioning_enabled` (default `true`) inside the same `deployment_portal_monitoring_routes_enabled` block as the rest of the stack. Ansible renders `{{ monitoring_config_dir }}/grafana/provisioning/datasources/datasources.yml` (Prometheus datasource, `uid: prometheus`, `isDefault: true`; Alertmanager datasource, `uid: alertmanager`, linked via `jsonData.alertmanagerUid` on the Prometheus datasource so Grafana's alerting UI can show Alertmanager state — this is the Prometheus↔Alertmanager↔Grafana inter-linking) and `{{ monitoring_config_dir }}/grafana/provisioning/dashboards/dashboards.yml` (a `file`-type dashboard provider pointing at `/var/lib/grafana/dashboards`, folder **"Cloudera Monitoring"**). Dashboard JSON files listed in `monitoring_grafana_dashboard_files` (under `ansible-playbooks/files/grafana_dashboards/`) are copied (not templated) to `{{ monitoring_config_dir }}/grafana/dashboards/` and bind-mounted read-only into the Grafana container. Defaults include **CDP Ops Overview**, **Cloudera Cluster Overview**, node/process exporter, blackbox probes, **cAdvisor — Cluster Containers**, **cAdvisor — Deep Dive**, **Docker — Containers Detail**, **Kubernetes — Workloads Detail**, **Longhorn — Storage Detail**, and **PostgreSQL — CM Database**. The PostgreSQL dashboard is backed by the pinned latest `postgres_exporter` container on the private monitoring network and shows availability, connections, SCM database size, transactions, cache efficiency, and deadlocks. Its connection string is written only to the monitoring `.env` file (mode `0600`); database unavailability makes the Prometheus target report down without failing the idempotent monitoring/portal run. Host cAdvisor enrollment covers ECS masters/workers using Docker when available and Podman as a fallback; the ops/IPA host is covered by the monitoring Compose cAdvisor, while CM and Runtime nodes use node/process exporters. Runtime storage mounts (`/var/lib/docker`, `/var/lib/containerd`, `/var/lib/containers`) and `/dev/kmsg` are added only when they exist on that host, so mixed ECS runtime layouts remain deployable. Kubernetes and Longhorn workload panels use the `io_kubernetes_*` labels exported by cAdvisor on ECS hosts. Native Longhorn capacity/usage panels query `longhorn_*` metrics and remain empty until a Longhorn manager metrics endpoint is explicitly made reachable to this external Prometheus; the automation does not weaken Kubernetes network exposure by creating a public NodePort automatically. All panels use the fixed `uid: prometheus` datasource. To import full community dashboards instead (optional): **Dashboards → New → Import**, ids **1860** (Node Exporter Full) and **249** (process-exporter). Set `monitoring_grafana_provisioning_enabled: false` to skip provisioning entirely.

Runtime and ECS/Data Services portal links remain deployment-aware. PostgreSQL CM-database discovery is preferred; when it is unavailable, portal refresh uses the CM services API before URL gating. A numeric ECS CM service ID proves ECS deployment, and a non-empty base-cluster services response proves Runtime deployment, preventing transient database discovery failures from removing valid deployed-service URLs.

The optional CM database discovery query executes on the PostgreSQL inventory host through its local Unix socket using `runuser --user postgres`. It does not depend on PostgreSQL accepting a TCP connection to the host's private IP, and it does not place the SCM database password in the command environment. A failed optional query prints its return code and non-secret stderr so portal runs no longer silently suppress the reason numeric Workloads/Longhorn links could not be built.

After ECS deployment is confirmed, the portal always renders the ECS control-plane entry points for Data Warehouse (`/dw/`), Data Engineering (`/dex/`), and AI Workbench (`/ml/`). A cached Data Services catalog replaces these generic control-plane URLs with discovered service/instance URLs when available, but cache presence is not required for the links to appear. Kubernetes Workloads and Longhorn use the numeric CM ECS service path, while Hue is generated from the deployed Runtime service configuration.

Radar deployment detection runs after both PostgreSQL and CM API ECS discovery, so a portal-only refresh cannot skip the Kubernetes probe merely because database discovery was unavailable. Confirmed ECS deployment also confirms the prerequisite Runtime base cluster for portal URL rendering.

A successful CM API response for the `ecs` service is sufficient to enable the ECS platform, Radar, and Data Services sections even when CM omits its internal numeric service ID. The numeric ID remains necessary only for CM-hosted Workloads and Longhorn child paths and is filled from the local CM database query/cache.

**Prometheus alerting rules + Alertmanager receiver:** Gated by `monitoring_alert_rules_enabled` (default `true`). Ansible renders `{{ monitoring_config_dir }}/rules/alerts.yml` with scoped groups (toggle per area via `monitoring_alert_node_rules_enabled`, `monitoring_alert_process_rules_enabled`, `monitoring_alert_blackbox_rules_enabled`, `monitoring_alert_cadvisor_rules_enabled`): **node** — `NodeExporterDown`, `HostHighCpuLoad`, `HostHighMemoryUsage`, `HostDiskSpaceLow` / `HostDiskSpaceCritical`; **process** — `ProcessExporterDown`, optional `ProcessGroupHighCount` when `monitoring_alert_process_high_count_enabled: true`; **blackbox** — `BlackboxProbeFailed`, `BlackboxSslCertificateExpiringSoon` (TLS probes only); **cAdvisor** — `CadvisorTargetDown`, `OpsStackContainerAbsent`, `OpsStackContainerHighMemory`; **scrape** — `PrometheusTargetDown`. Thresholds and `for:` durations are in `group_vars/all.yml` (`monitoring_alert_*`). Optional `monitoring_alert_runbook_base_url` adds `runbook_url` labels when set. Prometheus loads rules via `rule_files: [/etc/prometheus/rules/*.yml]` and forwards to Alertmanager (`alerting.alertmanagers` → `{{ monitoring_alertmanager_container }}:9093` in `prometheus.yml`). Alertmanager **route** uses receiver **`default`** (`monitoring_alertmanager_group_by`, default `[alertname, severity]`). External notify integrations (all optional on the `default` receiver): `monitoring_alertmanager_receiver_webhook_url`, `monitoring_alertmanager_slack_api_url` + `monitoring_alertmanager_slack_channel`, or SMTP via `monitoring_alertmanager_smtp_smarthost` + `monitoring_alertmanager_email_to` (and optional SMTP auth vars). Child routes: `monitoring_alertmanager_route_child_receivers` + `monitoring_alertmanager_extra_receivers`. With every integration empty, alerts remain visible in Prometheus / Alertmanager / Grafana only. Verify: Prometheus **Alerts** or **Status → Rules**; Alertmanager **Alerts**; Grafana folder **Cloudera Monitoring** after play **32**.

**pgAdmin 502 / :5050 unreachable:** On **ipaserver** (or portal host), `cd {{ deployment_portal_config_dir | default('/opt/cldr-deployment-portal') }}` then `docker ps -a --filter name=cldr-portal-pgadmin` and `curl -sS -o /dev/null -w '%{http_code}' http://127.0.0.1:5050/`. Caddy must reverse-proxy **`pgadmin:80`** (compose service name). Fix: re-run Jenkins **PORTAL** or `docker compose -f docker-compose.yml up -d --force-recreate pgadmin caddy`. Ansible task `verify_deployment_portal_pgadmin.yml` fails with `docker logs` on error; set `deployment_portal_pgadmin_debug_logs: true` for extra log output after a successful sync.

**pgAdmin image / version banner:** Default **`deployment_portal_pgadmin_image: dpage/pgadmin4:9.20.0`**, the latest stable release audited on 2026-12-17. Jenkins **PORTAL** runs **`docker compose pull pgadmin`** when **`deployment_portal_pgadmin_pull_on_sync`** is true (default), then recreates the container when the pinned image or `.env`/compose changed. Do not use the floating `:latest` tag for deployment reruns: an upstream image refresh can change Python/libpq behavior without a repository change.

**pgAdmin connection prompt:** Read the red error below the password box. The server preset uses `postgres_host_fqdn`, matching the original pgAdmin configuration and the PostgreSQL certificate identity. Because the container does not necessarily use the cluster/IPA resolver, Compose adds an `extra_hosts` entry that maps this FQDN to the database host's `private_ip`, then `ansible_host`, with the FQDN only as a final fallback. Passwords cannot be imported in `servers.json`, so Ansible renders `{{ deployment_portal_config_dir }}/pgadmin-pgpass` from the effective `postgres_password` with mode **0600** and Compose mounts it read-only as `/var/lib/pgadmin/.pgpass`; its host field uses the same FQDN. A direct mount is required because the image's `PGPASS_FILE` entrypoint copy runs only while initially creating `pgadmin4.db`, but Docker retains the image's anonymous `/var/lib/pgadmin` volume across ordinary container recreation. The default `deployment_portal_pgadmin_postgres_sslmode: prefer` preserves the original SSL-preferred behavior. On a new deployment, PORTAL precedes CM_INSTALL, so verification skips database login while no PostgreSQL unit exists; play 23 in CM_INSTALL remains the sole database installer. Once installed, the gate resolves the unit matching `postgresql_version` and starts it when stopped; it never restarts a running database. Startup and login failures include the exact unit status and journal. Ambiguous units also include listener and process evidence. If startup fails, repair the database or re-run PostgreSQL play **23**; DNS failures do not require password rotation.

**pgAdmin restart loop / invalid email:** pgAdmin rejects `PGADMIN_DEFAULT_EMAIL` values like `admin@cldrsetup.local` (legacy clusters using `admin@{{ cluster_domain }}`). Set `pgadmin_default_email` to a syntactically valid address (default `admin@example.com`), re-render compose, then on the portal host: `cd /opt/cldr-deployment-portal && docker compose up -d --force-recreate pgadmin`.

**Cluster domain / Ozone TLS (HDDS-16034):** Default FreeIPA domain is `cldr.internal.arpa` (realm `CLDR.INTERNAL.ARPA`). Names under the IANA `.arpa` infrastructure TLD pass automation validation, including `*.internal.arpa`, `*.local.arpa`, and `*.home.arpa` (RFC 8375). Bare private suffixes (`.local`, `.internal`, `.lan`, `.corp`, `.home`, `.test`, `.localdomain` without a trailing `.arpa`) still fail with errors such as `Invalid domain` during Auto-TLS or `CertificateSignRequest`. **Ozone acceptance of `*.internal.arpa` / `*.local.arpa` is not confirmed** in community threads — operators accept that risk or choose `cluster.home.arpa` / `lab.example.com`. Validation runs in playbook **02** and `detect_identity.yml` (`validate_cluster_domain_ozone_hostname.yml`), and Jenkins `validate-prereqs.sh` checks domains you set in `ANSIBLE_GROUP_VARS_YAML` or tfvars. Grandfathered legacy values `cldrsetup.local` and `cldr.internal` warn only when explicitly overridden. Brownfield stacks that cannot rename DNS yet: `cluster_domain_skip_ozone_hostname_validation: true` in Jenkins/tfvars.

When multiple `*.pem` / `id_rsa` or `*license*` files exist in `ansible-playbooks/`, the wrapper prompts you to choose. Override with `ANSIBLE_PRIVATE_KEY`, `LICENSE_FILE`, or `CM_INFO_FILE`.

### Without wrappers (direct `ansible-playbook`)

Jenkins and `pvc_setup.sh` / `clone_and_run_pvc_automation.sh` are optional. From `ansible-playbooks/`:

```bash
ansible-galaxy collection install -r requirements.yml
export ANSIBLE_PRIVATE_KEY=/path/to/your-key.pem   # or place sshkey.pem / id_rsa in this directory
ansible-playbook -i inventory.ini 00_setup_ssh_preqs.yml --private-key "$ANSIBLE_PRIVATE_KEY"
ansible-playbook -i inventory.ini 27_setup_cm_autotls.yml --private-key "$ANSIBLE_PRIVATE_KEY"
```

Playbooks resolve SSH keys and Auto-TLS material on the **control machine** via `ANSIBLE_PRIVATE_KEY`, files under `ansible-playbooks/`, or `group_vars` (`cm_private_key_path`, `cm_node_sudo_password`). Wrappers only set the same env vars and `--private-key` for convenience.

| Target OS | CM repo mode | Notes |
|---|---|---|
| RHEL 8/9/10 | `public` or `internal` | Internal mirror: RPM + `createrepo` + CDH parcel |
| Ubuntu 22.04 / 24.04 | `public` or `internal` | Internal mirror: apt `.deb` mirror + CDH parcel; public uses official `cloudera-manager.list` |

**CDH base cluster:** Parcel suffix defaults to `auto` — `jammy`/`noble` on Ubuntu workers, `el8`/`el9` on RHEL. Override with `cdh_parcel_os_suffix: noble` etc.

### Phased deployment (`pvc_setup.sh`)

```bash
DEPLOY_PHASE=1 ./pvc_setup.sh    # prerequisites (00–09)
DEPLOY_PHASE=2 ./pvc_setup.sh    # identity: FreeIPA or AD (auto-detect)
DEPLOY_PHASE=3 ./pvc_setup.sh    # CM install (17/18/19/20/21)
DEPLOY_PHASE=4 ./pvc_setup.sh    # autotls, kerberos, CMS, base cluster, ECS (if inventory has ecs-* groups)
DEPLOY_PHASE=5 ./pvc_setup.sh    # ECS cluster only (27)
DEPLOY_PHASE=all ./pvc_setup.sh  # full flow
```

**Dry run** (preview changes without applying):

```bash
# Ansible — check mode + diff
DRY_RUN=true DEPLOY_PHASE=1 ./pvc_setup.sh
./pvc_setup.sh --dry-run

# Via wrapper
DRY_RUN=true DEPLOY_PHASE=3 ./clone_and_run_pvc_automation.sh

# Terraform — plan only (no apply, no inventory copy)
DRY_RUN=true ./clone_and_run_terraform.sh
```

Set `ANSIBLE_DIFF=false` to omit `--diff` during Ansible dry runs. CM API playbooks (`31`, `33`) may still call Cloudera Manager APIs even in check mode.

Identity is auto-detected: `[ipaserver]` in inventory → FreeIPA; empty ipaserver + `ad_kdc_host` → AD.

For standalone Data Services recovery, run:

```bash
ansible-playbook -i inventory.ini 34_setup_ecs_data_services.yml --private-key "$ANSIBLE_PRIVATE_KEY"
```

For CAI with TLS enabled, `cml-tls-secret` is validated before
`createWorkspace`. FreeIPA deployments use the existing wildcard certificate
profile. AD, external-PKI, and identity-provider-free deployments must either
pre-create a valid `kubernetes.io/tls` secret or set controller-side
`ecs_cai_tls_certificate_path`, `ecs_cai_tls_private_key_path`, and
`ecs_cai_tls_ca_bundle_path`. The certificate must cover
`<ecs_cai_static_subdomain>.<ecs_app_domain>` and
`*.<ecs_cai_static_subdomain>.<ecs_app_domain>`. Automation rejects missing,
self-signed/untrusted, expired, wrong-SAN, or mismatched-key material before
workspace submission and never creates a temporary certificate.
When preflight adopts an existing active or provisioning workspace, its
reported endpoint is authoritative and pre-create TLS convergence is skipped.
Automation does not create validation directories, stage certificates, or
mutate the workspace TLS secret on that rerun.

ECS install owns authoritative FreeIPA records and CoreDNS reconciliation.
CoreDNS resource names are discovered from the installed Kubernetes topology:
the ConfigMap containing `Corefile`, the deployment that mounts it, and the
Service selecting that deployment. The configured RKE2 names are preferences,
not hard requirements, so Helm/chart naming changes do not cause repeated
`NotFound` retries.
The pre-First-Run `rke2-coredns` `HelmChartConfig` is built from structured
Ansible data and YAML-serialized at both document levels. This prevents a
malformed embedded `valuesContent` document from blocking the RKE2 CoreDNS
Helm install and cascading into Istio/ztunnel DNS timeouts.
If ECS First Run fails before or during this discovery, automation prints
`kube-system` plus `istio-ingress` resources, gateway deployment details, and
recent events. An AppArmor deprecation warning is informational; a Helm
`timed out waiting for the condition` requires the ingress pod/event details.
Playbook 33 and its phased installer perform that reconciliation. Playbook 34
does not rewrite CoreDNS or create Kubernetes DNS probe pods during Data
Services post-install. If the optional `node-local-dns` ConfigMap exists, its root
`.:53` forward target is changed from `__PILLAR__UPSTREAM__SERVERS__` to the
already validated identity DNS forwarders, then its DaemonSet is rolled and
awaited. The `cluster.local`, `in-addr.arpa`, and `ip6.arpa` blocks remain
pointed at `__PILLAR__CLUSTER__DNS__`. This behavior defaults on through
`ecs_node_local_dns_reconcile`; set it to `false` only when node-local DNS is
managed externally. Fresh IPv4-only pod probes must resolve CM, the ECS
console, and the effective FreeIPA or Active Directory LDAP endpoint through
the normal Kubernetes DNS Service, then independently connect to the
validated IPv4 addresses on CM 7183 and LDAP 636.

CoreDNS must forward both the cluster domain and its authoritative reverse
zone to identity DNS. `ecs_coredns_reverse_zones` is normally empty, which
derives the deployment `/16` reverse zone from the identity DNS forwarder;
set it explicitly for a different reverse-zone boundary. Data Services
reconciles A/PTR records for base workers and verifies both directions from a
fresh Kubernetes pod before creating CDW workloads. This prevents Java SASL
canonicalization from requesting ZooKeeper principals for cloud-provider PTR
names such as `ip-172-31-...compute.internal`.
When the Service path remains transiently inconsistent after bounded retries,
the same fresh pod may query one ready CoreDNS endpoint directly. The fallback
is accepted only when every required A answer and direct TCP dependency check
succeeds; it never pins workloads or mutates DNS configuration itself.
Authoritative Data Services backend reads then retry separately before any
mutation. The pod logs its resolver configuration and reports each FQDN
separately. DNS/TCP verification uses at most
`ecs_data_services_dns_probe_attempts` attempts (default `3`). Failed DNS
records wait `ecs_data_services_dns_probe_retry_delay` seconds (default `31`)
between attempts so each retry occurs after the managed CoreDNS 30-second
negative-cache TTL; successful records are not retried. The independent
pod wait bound only covers scheduling and image startup.

Fresh pod and CoreDNS Service/endpoint success does not prove that the
long-lived Service Discovery JVM has refreshed its resolver state. Stale DNS
inside `cdp-release-thunderhead-servicediscoverysimple` can cause
remote-context errors, failure to fetch cluster details, misleading
SDX-not-found messages, `UnknownHostException: cldr-mngr...`, or DB Catalog
secret-install failures while retrieving CM LDAP configuration even while new
pods resolve CM correctly. Playbook 34 restarts and waits for only that
deployment after DNS verification and before Data Services submissions. Set
`ecs_data_services_refresh_service_discovery_dns: false` only for diagnostic
isolation. The equivalent manual recovery is:

```bash
sudo /var/lib/rancher/rke2/bin/kubectl \
  --kubeconfig /etc/rancher/rke2/rke2.yaml -n cdp \
  rollout restart deployment/cdp-release-thunderhead-servicediscoverysimple
sudo /var/lib/rancher/rke2/bin/kubectl \
  --kubeconfig /etc/rancher/rke2/rke2.yaml -n cdp \
  rollout status deployment/cdp-release-thunderhead-servicediscoverysimple \
  --timeout=5m
sudo /var/lib/rancher/rke2/bin/kubectl \
  --kubeconfig /etc/rancher/rke2/rke2.yaml -n cdp \
  logs deployment/cdp-release-thunderhead-servicediscoverysimple \
  --all-containers=true --since=10m --tail=300
```

Do not restart CoreDNS, DWX, CDE, or CAI for this condition. Do not mutate
FreeIPA principals or keytabs.

When a healthy CDE service already exists, CDE preflight also describes that
service through the Management Console before submitting a new service. This
exercises the same Management Console-to-Cloudera Manager DNS/API path used by
`enableService` and retries transient `UnknownHostException` failures after the
CoreDNS negative-cache interval without restarting or rewriting CoreDNS.
CDW and CAI retain their existing authoritative `dw_cluster_info` and
`ml_info` preflight behavior, but those read-only calls use the same bounded
retry interval so transient backend DNS/cache errors clear before any
principal, cluster, TLS, or workspace mutation begins.

Terminal failed
CDW/CDE/CAI resources are reported without automated disable, deletion,
recreation, backend restart, or datastore mutation; independent service
boundaries still allow later selected services to run before the final
aggregate failure.

If CDW preflight finds an existing cluster in the exact case-insensitive
`Deactivated` state, it stops before submission.
The pinned `cloudera.cloud` `dw_cluster` module cannot reactivate an existing
Deactivated cluster. Fresh activation uses Low Resource Mode by default
(`ecs_cdw_low_resource_mode: true`) through the repository-local
`cdw_private_dwx` module and the exact DWX v2 UI payload. The module opens an
ephemeral local-console session and submits `enableLowResourceMode: true`;
credentials and cookies are never persisted or logged. Its password argument
is module-redacted, while a failed activation reports only the safe HTTP status
and parsed DWX error response instead of a fully censored Ansible result. Hive,
Impala, and Trino creation combines
`ecs_cdw_vw_tshirt_size: xsmall` with the resource template named by
`ecs_cdw_vw_resource_template_name` (default `Reduced resources`). The
playbook lists private resource templates, requires a matching entity-specific
template, and resolves its ID/slug (for example `hive-low` for the display
name `Reduced resources`). The signed v1 `createVw` endpoint accepts but
silently ignores that private field for Hive. Playbook 34 therefore reproduces
the exact DWX v2 UI creation contract: it derives the account and image
version, opens an ephemeral local-console session from configured Ansible
credentials, and submits `xsmall`, the template ID, resource pool, and captured
UI autoscaling/query-isolation defaults. Login and cookie-bearing tasks use
the live UI route `/dwx/api/v2/environments/<cluster-id>/llaps?start`; the
path segment is the CDW cluster ID, not the environment name. These tasks use
`no_log`, and no session token is persisted. For Hive,
the generated query executor must request no more than
`ecs_cdw_hive_reduced_executor_memory_max_gib` (default 64 GiB); this catches
silent fallback to the standard approximately 111 GiB executor before the
long warehouse wait. Existing clusters and
warehouses are reused as-is because these are creation-time settings; delete
and recreate standard-resource resources when conversion is required. Before
CDW deactivation/deletion, remove Hive and Iceberg federation connectors,
especially after deleting Trino. A concurrent transition to `Deactivated`
terminates structured polling promptly, but only `Running` passes the final
success assertion.

CDW preflight also verifies the Base security boundary without mutation:
CM `kerberosInfo` must be enabled for the configured realm/KDC and the Base
HDFS service must use Kerberos authentication. If this gate fails, rerun
playbooks 30 and 31; do not generate, retrieve, or rotate a CDW keytab
manually.

Database Catalog health is determined from the generated Kubernetes workloads,
not only the CDW API lifecycle status. An API status of `Running` does not
override a non-Ready container or `CrashLoopBackOff`. After a FILE credential
cache update, automation force-refreshes the catalog even when its initial API
status was already `Running`, then requires the metastore configuration and
pod environment to converge before accepting the catalog. During a fresh
catalog transition, the guarded recovery path does not call `start-dbc`;
instead it waits until the CDW API persists the FILE cache, the generated
StatefulSet and pod contain that value, and the metastore container is Ready.
Successful `update-dbc` submission alone is not treated as convergence.

Give every fresh Base/ECS deployment a unique `ecs_cdp_environment_name`.
Automation reuses an exact-name environment idempotently but does not adopt a
sole differently named environment by default. This avoids binding a new Base
cluster to stale SDX/environment metadata from another deployment. Enable
`ecs_cdp_environment_adopt_single_existing=true` only for a verified migration
where the existing environment is confirmed to belong to the current
Base/ECS deployment.

CDW activation follows the manual UI and `cloudera-labs/cloudera.cloud`
minimal request: the API receives the environment identity and no custom
Kerberos hostname by default. For FreeIPA, automation idempotently creates the
standard `host/dwx-env-<environment>.cdp.local@<realm>` and
synthetic host container with `force: true`, then asks CM's supported
`generateCredentialsAdhoc` command to create the absent
`hive/dwx-env-<environment>.cdp.local@<realm>` service and its initial KDC key
together. It waits for completion and verifies the Hive service reports
`has_keytab: TRUE`. Automation never runs `ipa-getkeytab` or handles keytab
bytes. CM/CDW own retrieval and later rotation. This is essential for retries
because failed activation state can retain keytab material; out-of-band key
mutation can then cause
`KDC_ERR_PREAUTH_FAILED` in both automation and the UI.

The internal command is bounded by
`ecs_cdw_credential_command_poll_retries`,
`ecs_cdw_credential_command_poll_delay`, and
`ecs_cdw_credential_command_request_timeout` (approximately five minutes by
default, including HTTP request time). A timeout reports the last CM command
state and directs operators to `cloudera-scm-server.log`; do not repeatedly
submit the command or generate the keytab outside CM.

FreeIPA health is owned by identity playbook 12, which starts and verifies
Directory Server and `krb5kdc` and applies the AES enctype policy. Cloudera
Manager automatic principal provisioning is owned by Kerberos playbook 30,
which rechecks FreeIPA, validates KDC reachability, configures Red Hat IPA,
imports Account Manager credentials, performs required CM restarts, and
verifies the final integration. CDW intentionally does not duplicate those
steps.

CDW preflight does not delete host or Hive principals. An empty
`dw_cluster_info` response is not a safe deletion signal because DWX can still
retain an activated environment and keytab state. Preserve CM/CDW-owned key
state and use supported DWX recovery when activation reports an existing
cluster or keytab validation failure; do not repair it by deleting principals
or mutating key material.

If an operator or older automation pre-created the Hive service without a
key, playbook 34 stops before submission. CM cannot repair that state with
`generateCredentialsAdhoc`: it skips the existing service and later fails
`merge_credentials.sh` because no component keytab was produced. While CDW is
deactivated, confirm `has_keytab: FALSE`, remove only that keyless Hive
service, preserve the host object, and rerun. Never delete a keyed principal
or combine this recovery with `ipa-getkeytab`.

If the service is absent but CM `generateCredentialsAdhoc` reports only
`No roles required Kerberos credentials to be generated`, CM still has a
stale unused credential record. With CDW deactivated, run playbook 34 once
with:

```yaml
ecs_cdw_repair_stale_cm_credentials: true
ecs_cdw_repair_stale_cm_credentials_confirm: <environment-name>
```

The exact environment confirmation permits only CM
`deleteCredentialsMode=unused`, followed by ad-hoc Hive credential generation
and FreeIPA `has_keytab: TRUE` verification. It never requests deletion mode
`all`. Remove the recovery settings immediately after success.

If `warehouse-<environment>/metastore-0` reports
`kinit: No KCM server found while getting default ccache`, the generated
container inherited a KCM default but has no KCM daemon. Playbook 34 reads the
Database Catalog configuration with `dw describe-dbc-config` and applies
`KRB5CCNAME=FILE:/tmp/krb5cc_metastore` through additive
`dw update-dbc --config` only when missing or different. CDW stores this
environment value in
`applicationConfigs.metastore.configBlocks[id=env]`; automation merges it into
the live block so existing values such as `SERVICE_OPTS` remain intact. The
supported update sends only that minimal metastore `env` patch; it does not
echo generated read-only configuration back to CDW. If the persisted
configuration is correct but the generated metastore pod is stale, automation
uses `dw start-dbc --force-refresh` and verifies the recreated pod. The
verification is bounded by `ecs_cdw_workload_refresh_retries` and
`ecs_cdw_workload_refresh_delay` (defaults: 60 attempts, 10 seconds). The
reconciliation
is controlled by
`ecs_cdw_workload_file_ccache_reconcile` (default `true`) and is idempotent;
the CDW control plane persists and renders the setting. The private activation
API cannot accept Database Catalog service configuration. On a fresh catalog
observed in any nonterminal transitional status whose generated pod lacks the setting,
automation therefore keeps the FILE cache on the metastore StatefulSet and
recreates only a generated `metastore-0` that still carries the stale cache.
While CDW rejects `update-dbc` in a transient lifecycle state, each bounded
retry rechecks the persisted configuration and restores the generated
StatefulSet before retrying the supported API update. A generated pod whose
current or previous logs still report KCM is recreated even when its visible
environment already says FILE, which clears a stale failed pod incarnation.
This prevents the CDW operator from reintroducing KCM during the gap between a
one-time Kubernetes bootstrap and API persistence. Fresh-catalog convergence uses
`ecs_cdw_dbc_wait_retries` and `ecs_cdw_dbc_wait_delay` (defaults: 40
attempts, 30 seconds); the later workload refresh remains bounded by the
separate ten-minute refresh window. The `Updating` case covers a persisted
API setting whose stale pod still blocks completion. A fresh catalog continues
its natural `Accepted`/`Starting` activation after FILE-cache persistence;
automation does not call `start-dbc --force-refresh` during that initial
lifecycle. Force-refresh remains limited to established stale or intentionally
stopped catalogs. Because a successful `update-dbc` response can precede
configuration-read propagation, automation polls `describe-dbc-config` until
the metastore application `env` block exposes the expected FILE cache before enforcing the final
configuration assertion. Automation does not modify the PVC, database,
service, or Kerberos principal.
If convergence still fails, diagnostics include the metastore StatefulSet
FILE-cache value and generation, pod description, current and previous
metastore logs, and namespace events.

When a database catalog fails while `metastore-0` is Pending, the failure
diagnostics describe every Pending pod and report namespace events, PVC state,
and node allocatable CPU/memory and taints. Use the `FailedScheduling` event
message to correct capacity, affinity/taints, or storage binding; do not delete
the generated metastore pod or PVC.

The database catalog status wait also has a read-only stale-status fallback,
enabled by `ecs_cdw_catalog_kubernetes_health_fallback`. It accepts the exact
`warehouse-<environment>` namespace only when the catalog API returned a
record, `metastore` and `hue-query-processor` are both present, and every
non-Job pod is Running with all containers Ready. This prevents a healthy
catalog from failing a rerun solely because the control-plane status remained
stale; it does not create, patch, restart, or delete Kubernetes workloads.

Playbook 34 creates the Virtual Warehouse types selected by
`ecs_cdw_virtual_warehouse_types` after the default database catalog becomes
healthy. The default is `[hive, impala, trino]`, so all supported engines are
created when missing and retained when healthy. Override the list only when a
deployment intentionally excludes an engine. Selected warehouses are
converged sequentially in
Hive, Impala, then Trino order, waiting for each warehouse to become healthy
before submitting the next. This avoids the simultaneous resource-reservation
burst produced by submitting all three together.
`Running`, `Stopped`, and `Suspended` are accepted as healthy rerun states so
an autosuspended existing warehouse does not block the next warehouse or CDE.
The defaults use the smallest `xsmall` template and
`root.<environment>.cdw` resource pool. Existing warehouses with the
configured names are retained. Override
`ecs_cdw_hive_vw_name`, `ecs_cdw_impala_vw_name`, `ecs_cdw_trino_vw_name`,
`ecs_cdw_vw_tshirt_size`, or `ecs_cdw_vw_resource_pool` only when the target
CDW deployment uses different established values.

Data Visualization uses the same required CDW resource-pool hierarchy and
defaults `ecs_cdw_dataviz_resource_pool` to
`root.<environment>.cdw`. Leaving the pool empty causes the private DWX
control plane to reject namespace creation after accepting the request.
Failed provisioning assertions include the Data Visualization service events.

Impala-specific creation settings are controlled by
`ecs_cdw_impala_options`, `ecs_cdw_impala_ha_settings`,
`ecs_cdw_impala_autoscaling`, and `ecs_cdw_impala_additional_quota`. Defaults
match the private-cloud UI's minimum xsmall selection. Query logging remains
control-plane-owned because the pinned CLI marks both query-log flags as
public-only. The pinned CLI does not expose the UI's named resource-template
selector; use the supported `ecs_cdw_vw_tshirt_size` input.
New Trino warehouses can additionally use `ecs_cdw_trino_autoscaling` and
`ecs_cdw_trino_additional_quota`. The autoscaling map is empty by default so
the CDW xsmall defaults, including two initial executors, remain authoritative.
Set only supported `trino*` autoscaling keys when a deployment needs different
worker bounds or delays.

Playbook 34 supplies `KRB5CCNAME=FILE:/tmp/krb5cc_cdw` when creating a
warehouse and then converges the setting through the supported
`dw update-vw --config` API. For Hive, it applies the value to common
configuration and the generated HiveServer2, query-coordinator, and
query-executor applications. Automation verifies the HiveServer2 and executor
pod environments before waiting for warehouse health. Generated Kubernetes
controllers are not patched or restarted directly.

If UI deletion leaves a failed private-cloud activation hidden in the DW
control plane, an explicitly confirmed CDW-only reset can reuse playbook 34's
temporary signed profile without exposing its credentials:

```bash
cd ansible-playbooks
ansible-playbook -i inventory.ini 34_setup_ecs_data_services.yml \
  -e ecs_data_services_deploy_enabled=true \
  -e '{"ecs_data_services_install":["cdw"]}' \
  -e ecs_cdw_force_reset_cluster_id=env-cldr \
  -e ecs_cdw_force_reset_confirm=env-cldr
```

This calls the supported `dw delete-cluster --force` operation, waits until
the exact cluster ID is no longer returned, and then continues with fresh CDW
activation. It does not delete the ECS environment, Base cluster, CDE, CAI, or
FreeIPA and does not mutate principals or keytabs. It does delete CDW catalogs
and virtual warehouses attached to that cluster, so confirmation must exactly
match the cluster ID. Before deleting the cluster, automation removes any
cluster-level Hive and Iceberg federation connectors used by Trino; these
connectors otherwise block Trino deletion and CDW deactivation. Automation
then describes the cluster and skips the reset unless its status is terminal
`Error` or `Failed`; stale recovery values therefore neither delete a healthy,
setting-up, running, or deactivated cluster nor abort its ordinary rerun. The
exact CLI response
containing both `Status Code: 404` and `Error Code: NOT_FOUND` is accepted as
already absent. Clear both reset variables immediately after the one recovery
run. All other describe or delete failures stop the playbook. If
`createPrivateCluster` then still
reports the same cluster ID as already activated, the inconsistency is
internal DWX datastore state and no public reset operation remains.

On a failed CDW activation, playbook 34 now emits a non-mutating boundary
report. It includes the control-plane environment identity and binding fields
returned by the installed CLI, CM `kerberosInfo`, base-cluster HDFS
authentication, expected FreeIPA host/Hive principal presence, recent CM
Kerberos log matches, and warehouse namespace discovery. Use the reported
`Likely failing boundary` before changing any principal. In particular,
`DWX-to-CM/KDC account-manager principal creation` means CM/base Kerberos
metadata is healthy but the product flow did not leave both expected
principals; re-import CM account-manager credentials and inspect CM/DWX logs
rather than creating a keytab manually.

---

## Scenario A — AWS deployment with FreeIPA

### 1. Provision infrastructure

From the repo root:

```bash
./clone_and_run_terraform.sh
```

This creates EC2 instances and generates `ansible_inventory.ini`. Copy or symlink it to `ansible-playbooks/inventory.ini`.

### 2. Ensure inventory has ipaserver

```ini
[ipaserver]
ipaserver ansible_host=<public_ip> private_ip=<private_ip> cldr_hostname=ipaserver
```

### Why FreeIPA install fails after lab re-runs (playbook 12)

Playbook **`12_setup_freeipa_server.yml`** (via **`11_identity_setup`**) restores the managed resolver and verifies external DNS before package metadata access, then installs **the latest FreeIPA packages available from the configured supported OS repositories** (`ipa_server_packages_state: latest`). This ordering repairs `/etc/resolv.conf` when an earlier interrupted FreeIPA run changed resolver state. FreeIPA DNF operations also exclude repositories in `ipa_server_disabled_repositories` (default `docker-ce-stable`), preventing an unrelated third-party mirror failure from blocking IDENTITY. Before hostname or DNS reconciliation, the brownfield domain guard reads `/etc/ipa/default.conf`; it accepts indented/case-insensitive `domain` entries and safely falls back to the lower-cased `realm` or `basedn` domain components when `domain` is absent. A confirmed mismatch remains fatal. A placeholder or partial `default.conf` containing none of those values only warns and defers to playbook 12, allowing fresh-install recovery to run instead of falsely reporting domain drift. When packages change on an existing configured server, it runs **`ipa-server-upgrade`** and restarts IPA before continuing. It then probes **`ipa --version`** for diagnostics and uses **`detect_ipa_server_install_state.yml`** (**`default.conf`**, partial debris, **`ipactl`** not configured) for the destructive decision. It skips uninstall and **`ipa-server-install`** when IPA is already configured (**`default.conf`**, no partial debris, **`ipactl`** not reporting **IPA is not configured** — **`ipactl`** rc≠0 from stopped services alone does not reinstall). A clean new host proceeds directly to installation without uninstall. A confirmed stale/partial server state with concrete install markers, or **`ipa_server_install_force: true`**, runs **`ipa-server-install --uninstall --unattended`** first (best-effort, non-fatal), then preflight (**`mkdir`** under **`/etc/ipa`** + **`ipa_server_etc_ipa_subdirs`** (e.g. **`/etc/ipa/custodia`**), **`/var/lib/ipa`** + **`ipa_server_var_lib_subdirs`**, **`/var/log/ipa`**, plus hostname/DNS asserts), then **`ipa-server-install --unattended`** with VPC **`--forwarder=`** or **`--no-forwarders`** per **`resolve_ipa_install_dns_forwarders.yml`**. The installed UI is capability-detected: portal/Caddy use `/ipa/modern-ui/` when `/usr/share/ipa/modern-ui/index.html` exists and otherwise use FreeIPA's supported `/ipa/ui/` application. `ipa_server_require_modern_ui` defaults to `false`; set it to `true` only when the React UI is a strict environment requirement. Repeated partial installs can still leave debris; use **`ipa_deep_recovery.yml`** or manual cleanup when uninstall alone is not enough.

**Manual `ipa-server-install` after a failed run (ipaserver, root):** When **`/var/log/ipaserver-install.log`** shows **`install_check`** / **`ipaconf.newConf`** / **`ipachangeconf`** with **`FileNotFoundError: [Errno 2]`** on **`/var/lib/ipa/sysrestore/...`**, **`/var/lib/ipa/sysupgrade/sysupgrade.state`**, **`/etc/ipa/default.conf`**, or **`/etc/ipa/custodia/custodia.conf`** (parent **`/etc/ipa/custodia`** missing), IPA is **not** configured (`ipactl status` → **IPA is not configured** / rc=4). Common causes: **sysrestore** debris after a partial install, or **`rm -rf`** under **`/var/lib/ipa`** / **`/etc/ipa`** that left parents without **`sysupgrade/`** / **`sysrestore/`** / **`custodia/`**. **`bind-utils`** / **`dig`** can work while install still fails — do not retry until paths are cleaned and you use **real** passwords (lab default **`PseTeam@123`**, same as Jenkins **`ipaadmin_password`** / **`common_password`**), not documentation placeholders like **`YOUR_DS_PASSWORD`** / **`YOUR_ADMIN_PASSWORD`**.

**Quick fix (custodia only):** `mkdir -p /etc/ipa/custodia` then re-run **`ipa-server-install`** or playbook **12**.

**One-liner (clean slate + dirs, then re-run install or playbook 12):** `ipactl status || true; rm -rf /var/lib/ipa /etc/ipa /etc/dirsrv/slapd-*; mkdir -p /etc/ipa/custodia /var/log/ipa /var/lib/ipa/{sysupgrade,sysrestore,backup,dnssec}`

```bash
# 1) Confirm broken / partial state
ipactl status
test -f /etc/ipa/default.conf && echo "default.conf present" || echo "no default.conf"
ls -la /var/lib/ipa/sysrestore/ 2>/dev/null || true
tail -n 40 /var/log/ipaserver-install.log

# 2) Unattended uninstall (interactive uninstall defaults to "no")
ipa-server-install --uninstall --unattended || ipa-server-install --uninstall --unattended --force

# 3) If ipactl still reports not configured, remove leftover trees
ipactl status || true
rm -rf /var/lib/ipa /etc/ipa
rm -rf /etc/dirsrv/slapd-*

# 3b) install_check writes default.conf, custodia.conf, sysupgrade.state — parents must exist after rm -rf
mkdir -p /etc/ipa/custodia /var/log/ipa /var/lib/ipa/{sysupgrade,sysrestore,backup,dnssec}

# 4) Fresh install — use lab/Jenkins passwords (default admin + DS: PseTeam@123 unless rotated)
FQDN="$(hostname -f)"   # must match inventory FQDN, e.g. ipaserver.cldr.internal.arpa
IP="$(hostname -I | awk '{print $1}')"
ipa-server-install --setup-dns --unattended \
  --hostname="${FQDN}" --ip-address="${IP}" \
  --domain=cldr.internal.arpa --realm=CLDR.INTERNAL.ARPA \
  --ds-password='PseTeam@123' --admin-password='PseTeam@123' \
  --no-dnssec-validation --no-reverse \
  --forwarder=172.31.0.2
```

For automated debris cleanup before install, run **`ansible-playbook -i inventory.ini ipa_deep_recovery.yml -e ipa_server_deep_recovery=true --limit ipaserver`**, then re-run **`ansible-playbook -i inventory.ini 12_setup_freeipa_server.yml --limit ipaserver`** (vars supply passwords and forwarders).

**IPA DNS forwarders:** Default **`dns_forwarders: no`** uses the **AWS VPC resolver** (`--forwarder=x.y.0.2` from the instance private IP) on EC2 when **`ipa_server_install_use_vpc_dns_forwarder: true`** (default). On bare metal, or when the VPC resolver cannot be computed, install falls back to **`--no-forwarders`**. Force **`--no-forwarders`**: set **`dns_forwarders: no-forwarders`** or **`ipa_server_install_use_vpc_dns_forwarder: false`**. Skipped installs (healthy **`ipactl`** + **`default.conf`**) get **`ipa dnsconfig-mod`** toward the VPC resolver when VPC mode applies.

**Jenkins IDENTITY / playbook 12:** The **Assert AWS VPC DNS forwarder** task runs only when **`ipa_install_dns_use_vpc_forwarder`** is true (after **`resolve_ipa_install_dns_forwarders`** finalize). On AWS with **`dns_forwarders: no`**, **`set_dns_facts`** should log **`Deployment environment: aws`** and a VPC resolver (for example **`172.31.0.2`**) in **`DNS nameservers`**; the **IPA install DNS forwarder mode** line should read **`VPC forwarder …`**, not **`--no-forwarders (fallback)`**. If VPC assert is skipped unexpectedly, check **`effective_deployment_env`** / **`effective_vpc_dns_resolver`** in the log and group vars **`ipa_server_install_use_vpc_dns_forwarder`**. **`ipa-server-install` failures** should print **`stderr`** and **`/var/log/ipaserver-install.log`** tail in the **Fail with ipa-server-install diagnostics** task (passwords are not logged; credentials are passed via environment variables).

**Port 389 / 636 conflict (partial install, `ipactl` rc=4):** Playbook **12** preflight fails before **`ipa-server-install`** when **`ss`** shows **389** or **636** listening while **`ipactl`** reports **IPA is not configured** (leftover **389-ds** / **`dirsrv`** from a failed install). Automation: **`ipa_deep_recovery.yml`** with **`ipa_server_deep_recovery: true`**, then re-run **12**. On **ipaserver as root**:

```bash
ipactl status || true
ss -tlnp | grep -E ':389|:636' || true
systemctl list-units 'dirsrv*' --all
# Stop stale Directory Server instances (instance name from /etc/dirsrv/slapd-*)
systemctl stop 'dirsrv@*' 2>/dev/null || true
systemctl stop dirsrv.target 2>/dev/null || true
pkill -u dirsrv ns-slapd 2>/dev/null || true
ss -tlnp | grep -E ':389|:636' || echo "ports 389/636 free"
# When ipactl still reports not configured, remove partial trees then re-run playbook 12
rm -rf /var/lib/ipa /etc/ipa /etc/dirsrv/slapd-*
mkdir -p /etc/ipa/custodia /var/log/ipa /var/lib/ipa/{sysupgrade,sysrestore,backup,dnssec}
```

If **`ipa-server-install`** fails with **port 389 already in use** in **`ipaserver-install.log`**, use the same steps before retrying.

**Existing public/upstream DNS zone:** Prefer setting `ipaserver_domain` to a
delegated internal subdomain such as `cldr.example.com`. If FreeIPA must use a
zone that already exists publicly, explicitly set
`ipa_server_install_allow_zone_overlap: true`; playbook **12** then passes
`--allow-zone-overlap`. This is intentionally opt-in because IPA becomes
authoritative for the whole zone on enrolled clients. Public records are not
merged automatically and must also be created in IPA DNS when internal clients
need them. The setting affects only a fresh `ipa-server-install`; healthy
existing IPA servers remain untouched on reruns.

### 3. Detect identity provider

```bash
ansible-playbook -i inventory.ini detect_identity.yml
```

Expected: `effective identity provider: freeipa`

### 4. Run Phase 1 (prerequisites)

```bash
bash pvc_setup.sh
```

Or run playbooks `00` through `09` individually.

The prerequisite phase installs `java_version` and explicitly selects that
runtime as `/usr/bin/java`. Installing OpenJDK alone is insufficient on an
image that already has a newer Java alternative selected. CM installation
revalidates the active major before installing or starting CM packages.

The default release combination is CM 7.13.5.0 with Runtime 7.3.5 and
`java_version: "21"`. On an affected older deployment that still requires Java
17, override `java_version`, rerun `06_prereq_setup.yml`, then rerun the
base-cluster phase so the management service restarts on the selected JVM.

### 5. Run Phase 2 (identity + DNS)

```bash
ansible-playbook -i inventory.ini 11_identity_setup.yml
```

### 6. Run Phase 3 (Cloudera Manager)

```bash
# Public repos (default) — archive.cloudera.com/p/
ansible-playbook -i inventory.ini 22_download_repos.yml \
  -e cm_repo_username="<user>" -e cm_repo_password="<pass>"

# OR internal mirror on cldr-mngr (RHEL: RPM; Ubuntu: apt):
# Set cm_repo_source: internal in group_vars/all.yml, then:
ansible-playbook -i inventory.ini 20_setup_cm_repos.yml \
  -e cm_repo_username="<user>" -e cm_repo_password="<pass>"

ansible-playbook -i inventory.ini 23_setup_postgres.yml
# Atlas/CLO DBs: included in group_vars `databases` (atlas_db_*, clo_db_*); created with other CM DBs in play **23** init SQL.
# Amazon Linux 2023 on cldr-mngr: `ensure_cm_postgres_databases` installs native `postgresql17` client (no PGDG); PostgreSQL server may still be 18 on that host or elsewhere.
# `ensure_cm_postgres_databases` delegates `psql` to `postgres_inventory_host`. Auto `psql -h` is `postgres_host_fqdn`, else DB private_ip, else ansible_host (not loopback — see RUNBOOK CM Postgres psql host). Override: `-e postgres_ensure_cm_db_psql_host=<host>`.
ansible-playbook -i inventory.ini 24_start_cm.yml
ansible-playbook -i inventory.ini 25_verify_cm.yml
ansible-playbook -i inventory.ini 26_setup_cm_license.yml
ansible-playbook -i inventory.ini 27_setup_cm_autotls.yml
# CM API probes: VPC private_ip from Jenkins (not same-host public EIP); manager IP/FQDN on cldr-mngr. SG must allow 7180/7183 from Jenkins to private IPs.
ansible-playbook -i inventory.ini 28_setup_cm_cms.yml
ansible-playbook -i inventory.ini 29_setup_cm_ldap.yml
ansible-playbook -i inventory.ini 30_setup_cm_krbs.yml
```

**Manual KDC account-manager import (CM API):** After `/cm/config` is set, POST credentials (use HTTPS `:7183` when Auto-TLS is on): `curl -sk -u admin:'<cm_admin_pass>' -X POST 'https://<cldr-mngr-fqdn>:7183/api/v59/cm/commands/importAdminCredentials?username=<principal-urlencoded>&password=<password-urlencoded>'` — then restart `cloudera-scm-server` and confirm `ImportCredentials` in `/var/log/cloudera-scm-server/cloudera-scm-server.log`.

**Kerberos encryption types (AES):** Defaults use **AES only** (`krb5_enc_types`: `aes256-cts aes128-cts` in CM; FreeIPA KDC via `/etc/krb5.conf.d/cldr-permitted-enctypes.conf`). RC4 is omitted because Java 17+ and Cloudera recommend AES. Do **not** set `allow_weak_crypto=true` unless you explicitly opt in with `krb5_allow_weak_rc4: true` in group_vars.

**Existing deployments** that already show `rc4-hmac` in the CM Kerberos wizard:

1. Re-run `12_setup_freeipa_server.yml` (or at least the ipaserver play in `30_setup_cm_krbs.yml`) to apply the IPA KDC snippet and restart IPA (`ipactl restart` when configured, else `krb5kdc`).
2. Re-run `30_setup_cm_krbs.yml` — it reconciles `KRB_ENC_TYPES` via the CM API even when `kerberized=true` (may restart Cloudera Manager).
3. In CM, **regenerate** cluster/service keytabs/principals so new keys use AES (CM Kerberos wizard or cluster Kerberos enablement flow). Principals created under RC4-default KDC settings may retain RC4 long-term keys until regenerated.

If `cm_admin_pass` is not the factory password (`cm_admin_bootstrap_pass`, default `admin`), `25_verify_cm.yml` and later playbooks reset the CM `admin` user to `cm_admin_pass` via the API on first successful connection.

CSD JARs for DataViz / NiFi / NiFi Registry are listed in `scm_csds_effective` during `24_start_cm.yml` (RHEL CM): built from `scm_csds_urls.j2` when `scm_csds` is empty, using `cdv_version`, `cfm_version`, and related vars. Play 24 downloads each URL directly to its exact basename under `/opt/cloudera/csd`; a failed download stops with the repository error instead of extracting a CDV parcel that may not contain the CSD JAR. By default `csd_respect_service_toggles: false` stages all configured CSDs so optional services can be enabled later; set it true to download only CSDs for enabled `base_cluster_install_services`. If a rerun adds or updates a CSD, play 24 restarts the active CM server so the descriptor is loaded. Set e.g. `cdv_version: "8.1.5"` and update `cdv_dataviz_csd_jar` to match the archive jar name, or pass an explicit `scm_csds` list of full jar URLs (replacing the auto-built list).

**CM remote parcel repositories:** Playbooks **25**, **31**, and **33** call `configure_cm_parcel_repo_api.yml`, which sets `REMOTE_PARCEL_REPO_URLS` to **pinned** CDH/ECS parcel directories plus CSD-related **parcel repository** paths only (`cdh_version`, `ecs_pvc_ds_version`, `cdv_version`, `cfm_version`). Default **`cm_parcel_repo_include_latest: false`** — use pinned version directories only. Never use `…/{latest}/parcels/` (invalid URI and not a real archive path). Optional float uses literal `…/latest/parcels/` via **`cm_parcel_repo_latest_segment: latest`** (CDH/ECS/CDV parcels only). **CDV** adds `…/cdv/<ver>/parcels/`; **CFM2** adds `…/cfm2/<ver>/redhat9/yum/tars/parcel` (not `…/parcels/` or `…/redhat8/yum` — those are CSD JAR download paths in `scm_csds_urls.j2` / **24_start_cm**). CDV/CFM dirs come from `scm_csd_parcel_repo_urls.j2` once (no duplicate merge). Scrub also drops deprecated Intel MKL, legacy wizard URLs, `.jar` paths, merged garbage URLs (`7180/cmf`, double `http://`), and any URL containing `{` or `}`. `cm_parcel_install_csd_repo_urls: false` prevents CM from re-adding CSD-derived spark/cdh6 URLs on scm-server restart.

**Example `REMOTE_PARCEL_REPO_URLS` (defaults in `group_vars/all.yml`, public archive, `cm_parcel_repo_include_latest: false`):**

```text
https://archive.cloudera.com/p/cdh7/7.3.5.0/parcels/
https://archive.cloudera.com/p/cdp-pvc-ds/1.5.5-h40000/parcels/
https://archive.cloudera.com/p/cdv/8.0.7/parcels/
https://archive.cloudera.com/p/cfm2/2.1.7.3004/redhat9/yum/tars/parcel
```

**Operator — refresh parcel repos after CM is up (playbook 25):**

```bash
cd ansible-playbooks
export ANSIBLE_PRIVATE_KEY="${ANSIBLE_PRIVATE_KEY:-$(pwd)/sshkey.pem}"
ansible-playbook -i inventory.ini 25_verify_cm.yml
```

Play **25** runs on `localhost`, delegates CM API calls to a reachable manager address, and applies scrubbed `REMOTE_PARCEL_REPO_URLS` plus `PARCEL_INSTALL_CSD_REPO_URLS=false` when `parcel_repo` is defined. Confirm in CM: **Administration → Parcel Settings → Remote Parcel Repository URLs** (Save & Verify should pass with no `{`/`}` paths). Re-run **31** / **33** later if you only need parcel repo alignment during cluster setup phases.

If CM shows **no CDV/CFM remote repos** after a run, check: (1) `cm_parcel_repo_include_cdv_parcel` / `cm_parcel_repo_include_cfm_parcel` are true and `cm_repo_source: public`; (2) `cm_parcel_repo_include_csd_archive_dirs: true` (default) so `scm_csd_parcel_repo_urls.j2` builds CDV/CFM paths — when false, set explicit `cm_remote_parcel_csd_repo_urls` or re-enable the toggle; (3) `cm_parcel_csd_respect_service_toggles: true` with `base_cluster_install_services.dataviz` / `nifi` / `nifi_registry` false yields an empty auto-built list from `scm_csd_parcel_repo_urls.j2` — leave `cm_parcel_csd_respect_service_toggles` at default **false** or enable those service keys; (4) override with explicit `cm_remote_parcel_csd_repo_urls` in `group_vars/all.yml`, Jenkins `ANSIBLE_GROUP_VARS_YAML`, or `-e`.

### 7. Run Phase 4 (CMS + base cluster)

```bash
ansible-playbook -i inventory.ini 28_setup_cm_cms.yml
ansible-playbook -i inventory.ini 31_setup_base_cluster.yml
ansible-playbook -i inventory.ini 33_setup_ecs_cluster.yml
```

`31_setup_base_cluster.yml` builds the cluster from
`templates/base_cluster_cluster_spec.j2`. Toggle services with
`base_cluster_install_services` in `group_vars/all.yml` or Jenkins
`ANSIBLE_GROUP_VARS_YAML` (allowed key `base_cluster_install_services`).
Cluster **create** runs only when the cluster does not exist in CM; adding
services to an existing cluster requires CM UI/API changes.

Fresh cluster creation follows the working Labs sequence rather than one
monolithic cluster-module request: cluster shell, Core Settings, host attachment,
CDH parcel activation, dependency-ordered services, role config groups, Master
and Worker host templates, role assignment without starting roles, Kerberos,
Auto-TLS, then one CM First Run. The repository pins `cloudera.cluster` v4.4.0:
its `service` module is used for services, while host-template creation and
application use the exact CM API through `cm_resource` because the standalone
`host_template` module was added in v5.

When a base cluster with the configured name already exists, playbook **31**
reads its current state, assigned hosts, and service types. A zero-host partial
cluster left by an interrupted create is deleted and recreated. A populated
cluster is never deleted: all requested service types must already exist, then
required Ozone/Hive/Ranger/Knox settings and the Ozone Recon role are reconciled,
the cluster is started if necessary, and CM runs
`deployClientConfigsAndRefresh`. The final cluster state and health are printed.

After cluster and ZooKeeper health pass, playbook **31** creates or verifies the
CM Data Context required by fresh CDE and other compute installations. The
default context is `SDX`, sharing `HDFS`, `HIVE`, `ATLAS`, and `RANGER`, matching
the Cloudera Labs base-cluster pattern. This does not restart or reconfigure
those healthy services; it registers them as a shareable Data Context before
the initialization marker is written. Without this object, CDE dex-base chart
installation fails with `Unable to get remote data context for cluster`.
Existing complete contexts are read without mutation; existing incomplete
contexts fail explicitly. Set `base_cluster_data_context_enabled: false` only
when the base cluster will never back ECS Data Services or another compute
workload.

Ranger UserSync is enabled by default and follows the deployment identity
provider:

```yaml
base_cluster_ranger_usersync_enabled: true
base_cluster_ranger_usersync_provider: auto
```

`auto` selects FreeIPA or Active Directory from `identity_provider_effective`.
Set the provider to `freeipa` or `ad` to choose one explicitly, `external` with
the `base_cluster_ranger_usersync_external_*` bind/search variables for another
LDAP directory, or `none` to omit the UserSync role and LDAP configuration.
An explicit `freeipa` or `ad` value must match `identity_provider_effective`;
the playbook refuses to activate both Ranger authentication modes. Setting
`base_cluster_ranger_usersync_enabled: false` or provider `none` leaves fresh
clusters on Ranger Admin `UNIX` authentication and omits UserSync. On an
existing cluster, it restores `ranger_authentication_method=UNIX` and sets only
the owned `ranger.usersync.enabled=false` key.

The mapping is inventory/domain driven and is applied to the CM
`RANGER_ADMIN` and `RANGER_USERSYNC` role config groups:

| Provider | Endpoint and DNs | Users and groups |
|---|---|---|
| FreeIPA | `cm_ldap_url` using `ipa_kdc_host`; base DN derived from `ipaserver_domain`; bind DN `uid=<ipaadmin_principal>,cn=users,cn=accounts,<base DN>` | users under `cn=users,cn=accounts,<base DN>` with `person`, `(uid=*)`, `uid`; groups under `cn=groups,cn=accounts,<base DN>` with `ipausergroup`, `(objectClass=ipausergroup)`, `cn`, `member` |
| Active Directory | `cm_ldap_url` using `ad_kdc_host`; base DN derived from `ad_domain`; bind identity from `ad_ldap_bind_dn` (defaults to the configured join identity as a UPN) | `ad_ldap_user_search_base` with `user`, `(sAMAccountName=*)`, `sAMAccountName`; `ad_ldap_group_search_base` with `group`, `(objectClass=group)`, `cn`, `member` |
| External LDAP | All endpoint, bind, base/search DN, object class, filter, and attribute values come from `base_cluster_ranger_usersync_external_*` | No deployment-specific host, domain, DN, or credential is embedded |

Ranger Admin is reconciled first, followed by UserSync. UserSync also owns
`ranger.usersync.enabled`, source implementation, delta sync, STARTTLS,
user/group scopes and filters, referral handling, case conversion, paging, and
the `nss` Unix backend default. The runtime mapping uses direct CM 7.1.8 role
configuration API names. Before an adopted cluster is changed, the playbook
checks that the installed CM/parcel schema exposes every owned key and fails
with the missing names rather than writing an unvalidated safety valve.

`ldaps://` is the default. Set `cm_ldap_scheme: ldap` and
`cm_ldap_starttls: true` only when the directory supports STARTTLS; STARTTLS is
rejected with an `ldaps://` URL. Under Auto-TLS,
`base_cluster_ranger_usersync_truststore_path` defaults to the agent global
truststore, which CM Auto-TLS places on every agent host. CDH setup checks the
file with privilege because the agent certificate directory is not generally
traversable by the Ansible SSH user. If it is genuinely unavailable and
`base_cluster_ranger_usersync_allow_plaintext_fallback=true`, Ranger Admin and
UserSync fall back to `ldap://` on port 389 without STARTTLS. Set the fallback
to `false` to require LDAPS. For a manually managed PKI, point the truststore
variable at a JKS containing the directory CA, or leave it empty to use the JVM
CA set. Bind passwords are
read from `ipaadmin_password`, `ad_ldap_bind_password`, or the external secret
variable and all rendering/reconciliation tasks suppress secret output.

Fresh and adopted Base clusters use the same role-config-group mapping. A
rerun compares only the owned keys, preserves unrelated operator settings, and
restarts the existing cluster only when those owned values changed.
Playbook **34** repeats the same idempotent create/verify gate before Data
Services provisioning, so a standalone rerun or an incomplete phase 4 cannot
submit CDE/CDW without the required `SDX` context. Control the two boundaries
independently:

```yaml
base_cluster_data_context_enabled: true
ecs_data_services_base_data_context_enabled: true
```

The first controls playbook 31 Base creation; the second controls playbook 34
Data Services preflight.

First Run failures are expanded from the parent CM command into failed service
commands and their child validation messages in Jenkins. First Run is submitted
for a newly created cluster or an existing cluster only while both the matching
cluster-UUID completion marker and the HDFS
`{{ base_cluster_hdfs_name_dir }}/current/VERSION` file are absent. CM may format
HDFS successfully and then report a later Hue, Knox, HBase, YARN, Spark, or
other service failure. On that rerun, playbook **31** preserves the formatted
namespace, runs only idempotent service initialization commands, and uses normal
cluster Start. It never resubmits First Run or formats the NameNode once the
HDFS VERSION file exists. A newly created CM cluster that finds an existing
VERSION file fails immediately rather than adopting or destroying unknown data.
For a new unformatted filesystem mounted directly at the configured NameNode
directory, playbook **31** removes only an otherwise-empty filesystem's
`lost+found` entry. Any other contents fail the preflight with their names before
First Run; they are never deleted implicitly.

Before submitting First Run, playbook **31** performs deterministic topology,
Hue role-colocation, Kerberos, NameNode-directory, and service-dependency
assertions that do not require running cluster services. It deliberately does
not run CM's cluster-wide `deployClientConfig` command while roles are stopped:
CM 7.13 client generators resolve runtime values from a commissioned healthy
ResourceManager and healthy role hosts, so that command fails on a valid fresh
cluster before First Run can start those prerequisites. CM First Run remains the
authoritative runtime configuration validation, with expanded failed-service
diagnostics. After startup, playbook **31** runs
`deployClientConfigsAndRefresh`, when the required services and hosts are
healthy.

The matching marker is recorded only after First Run, startup,
client-configuration refresh, ZooKeeper role validation, and every enabled
service with a non-gateway role reports `STARTED` with an accepted health
summary (default: `GOOD`). A normal initialized rerun uses cluster Start or a
controlled restart only when configuration or runtime health requires it. Set
`base_cluster_force_first_run: true` to deliberately resubmit First Run even
when the marker exists. The repository pins `cloudera.cluster` v4.4.0, which
predates the module's `force` option shown in newer cloudera-labs examples, so
playbook **31** calls the equivalent CM `firstRun` endpoint directly and retains
the composite command tree for diagnostics. Database and initial service
passwords use the `base_cluster_*` variables and should be overridden through
`ANSIBLE_GROUP_VARS_YAML` or an Ansible vault. Ranger initial passwords must
contain letters and numbers and be at least eight characters long. By default,
`base_cluster_ranger_admin_password` uses `common_password`, which defaults to
the FreeIPA administrator password. The Ranger Admin UI username is `admin`;
`rangeradmin` is the separate PostgreSQL database account.

Ordered Ozone repair runs only when Ozone is stopped or `BAD`. This applies to
an initialized cluster and to an interrupted First Run recovery; a partial
First Run by itself is not a restart reason. When recovery is required,
automation starts SCM alone, waits for authenticated SCM leadership, and then
starts the remaining Ozone roles. A partial First Run whose Ozone service is
already `STARTED` and not `BAD` preserves the running service.

The bounded final poll uses `base_cluster_service_health_retries`,
`base_cluster_service_health_delay`, and
`base_cluster_accepted_health_summaries`. On an initialized rerun, reconciled
service configuration or an existing runtime service that is stopped/BAD
triggers one controlled cluster stop/start before this gate so running roles do
not retain stale Hive, Ranger, Knox, Kafka, or Ozone configuration.

Cloudera Management Service is not restarted merely because CM First Run or
partial First Run recovery occurred. Its restart is change-driven: Auto-TLS
identity/truststore settings, Service Monitor JVM settings, Java runtime,
Hive parent-classloader providers, or Kerberos configuration must actually
change. Hive canary polling itself never triggers a blind CMS restart.

Hive parent-provider discovery requires `unzip` to inspect jar contents.
Prerequisite setup installs it on supported Red Hat and Debian families, and
the reconciliation helper fails closed if it is unavailable. It must never
report a clean classpath when jar inspection could not run.

RHEL 10 platform Python also requires the RPM-provided `python3-setuptools`
before Ansible's `pip` module can run, because the module imports
`pkg_resources`. Prerequisite setup installs and verifies that dependency
before upgrading pip or installing Python libraries. This extra bootstrap is
gated to RHEL 10+; the existing RHEL 8/9 Python 3.11 package flow is unchanged.

For the portal container runtime, RHEL 10 follows Docker's supported package
transition: remove `podman`, `podman-docker`, and the distribution `runc`
before installing Docker CE, `containerd.io`, and Compose from Docker's
RHEL 10 repository. Minimal RHEL 10 cloud kernels may omit the `xt_addrtype`
module used by Docker's iptables backend, while the matching
`kernel-modules-extra` build may no longer be present in enabled repositories.
The portal role therefore configures Docker 29+'s nftables backend on RHEL 10,
preserves other existing `daemon.json` keys, and enables IPv4 forwarding for
bridge networking. RHEL 8/9 retain their existing installation path. A daemon
startup failure includes bounded `systemctl status` and `journalctl` output in
the Ansible error instead of hiding the underlying cause.

Some RHEL 10 cloud images contain an installed `krb5-libs` errata build newer
than the version available from the release-pinned RHUI repositories. Before
installing FreeIPA client packages, the identity role runs a targeted
`dnf distro-sync krb5-libs` on RHEL 10 so `krb5-workstation` and its library
dependency come from one repository-consistent build. This is not a full-system
distribution sync and is skipped for RHEL 8/9 and Active Directory deployments.

During a fresh CM installation, the PostgreSQL configuration restart occurs
before `cloudera-scm-server` is started and the unit probe may return inactive
or absent. That probe is observational and does not block PostgreSQL startup.
CM is restarted and awaited only when it was active before the PostgreSQL
restart, preserving existing-cluster connection refresh behavior.

CFM 2.1.7.3004 publishes compatible RHEL 9 CSD/parcel-repository artifacts for
RHEL 10 CM hosts. With `csd_redhat_repo: auto`, the CFM CSD JAR and remote
parcel-directory templates map RHEL 10 to `redhat9`; RHEL 8 and RHEL 9 retain
their existing `redhat8` and `redhat9` paths. An explicit `csd_redhat_repo`
continues to override automatic selection.

CM can occasionally fail First Run at `WaitForKnoxGatewayReadyToServe` even
though the Knox process subsequently reaches `STARTED/GOOD`. Playbook **31**
reports that failed child command and leaves the completion marker absent; the
next rerun resubmits CM First Run rather than replacing the failed composite
command with a normal cluster Start.

`KNOX_GATEWAY=STARTED` only confirms the Java process is running. CM's
`checkTopologyDeployment.sh` separately polls
`/gateway/health/v1/gateway-status`; HTTP 200 with body `PENDING` means topology
deployment is not ready yet. The CSD's default bounded wait is 600 seconds.
Playbook **31** does not falsely convert `PENDING` to success or bypass the
failed First Run.

When `gateway.log` reports `Failed to configure truststore` followed by a
`PKIX path building failed` error while discovering the CM API, waiting cannot
recover the gateway: `cdp-proxy`, `cdp-proxy-token`, `cdp-proxy-api`, and
`cdp-datashare-access` cannot be generated. Playbook **31** configures the Knox
Gateway role's `ssl_client_truststore_*` settings from CM's Auto-TLS truststore
and password **after** `configureAutoTlsServices` and before First Run. It also
sets the Knox service `kerberos.auth.enabled` flag (when Kerberos is enabled)
and the KNOX_GATEWAY safety valve `gateway.cluster.config.monitor.cm.enabled=true`
plus `gateway.frontend.url`. When any of those change, **31** deploys Knox client
configuration and restarts an already-running Knox gateway so `gateway-site.xml`
on the host matches CM before topology discovery runs. An interrupted
initialization also forces the redacted truststore password to be refreshed,
preventing a stale Knox credential alias from producing `Keystore was tampered
with, or password was incorrect`. The expected generated `gateway-site.xml` value
is a non-empty `gateway.httpclient.truststore.path`; an empty value confirms the
trust configuration is missing.

After Knox is `STARTED`, **31** polls `https://<knox-host>:8443/gateway/health/v1/gateway-status`
until the response is no longer `PENDING` and no longer lists `cdp-proxy` or
`cdp-datashare-access` in the **Waiting for** section (same signal CM's
`checkTopologyDeployment.sh` uses). Tune `base_cluster_knox_cdp_proxy_topology_retries`
and `base_cluster_knox_cdp_proxy_topology_delay` when large clusters need more than
the default ~10 minutes.

`base_cluster_enable_kerberos: true` makes playbook **31** Kerberize every base
cluster it manages. Auto-TLS and CM KDC/account-manager integration must already
be active before cluster creation. For a newly created cluster, playbook **31**
renders the complete declarative security configuration from the working
Cloudera Labs Ozone Base reference for Core Settings, ZooKeeper, HDFS, YARN,
Ozone, Kafka, HBase, Atlas, Knox, and Solr. It requires the KDC and CM
account-manager credential marker and verifies every enabled security-sensitive
service **before any cluster service is started**. `configureForKerberos` and
credential generation are used only to converge a cluster that still reports
SIMPLE authentication; an already declaratively secured cluster proceeds to
Auto-TLS and CM First Run without repeating that wizard.

Before First Run, cluster Auto-TLS is considered complete only when CM reports
the cluster TLS flag **and** HDFS reports `hdfs_hadoop_ssl_enabled=true` with
`dfs_data_transfer_protection` set, DataNode transceiver port at least 1024, and
DataNode HTTPS port at least 1024. Playbook **31** reruns CM's
`configureAutoTlsServices` command when that complete DataNode tuple is
incomplete and refuses First Run if CM still reports a configuration that would
fail secure DataNode validation.

For an existing initialized cluster, the playbook checks HDFS authentication.
A cluster still using `simple` authentication is stopped, configured through
CM's `configureForKerberos` command, issued fresh credentials, restarted, and
refreshed. Completion is recorded only after CM reports
`hadoop_security_authentication=kerberos`; already Kerberized clusters skip the
transition. This leaves playbook **30** responsible for CM-wide KDC integration
and account-manager credential import.

Hue's `KT_RENEWER` requires its initial keytab login to receive a renewable TGT.
The Base master host template colocates `KT_RENEWER` with Hue's server roles,
and playbook **31** adds the role when adopting an interrupted cluster created
before that mapping existed. This auxiliary repair is excluded from destructive
partial-topology classification, so a missing renewer never causes cluster
recreation.
Playbook **12** reconciles the FreeIPA global policy to a 24-hour maximum ticket
life and 7-day maximum renewable life. Playbook **16** deploys matching
`ticket_lifetime` and `renew_lifetime` defaults under `/etc/krb5.conf.d` on
identity clients. This applies to existing hosts when the IDENTITY phase is
rerun and to future hosts during enrollment. After changing these settings,
restart a failed Hue `KT_RENEWER` role (or start the cluster) so it performs a
new keytab `kinit`; an already-issued non-renewable TGT cannot be converted by
`kinit -R`. Verify with `klist -f`: the TGT must include the renewable flag and
a non-empty `renew until` timestamp.

Kerberized Ozone client configuration also requires the Ozone service's
`hdfs_service` dependency to reference HDFS. HDFS itself references
`CORE_SETTINGS` through `core_connector`. Playbook **31** sets the Ozone→HDFS
dependency in the new-cluster template and reconciles it on existing Ozone
services. Without that dependency CM's Ozone CSD receives no `core-site.xml`; its
`deploy_client_configs` script fails at `add_to_site ''` with
`Could not find  or  is not a file`.

### Ozone SCM, SafeMode, and certificate signing

For new clusters, playbook **31** sets `ozone.scm.primordial.node.id` and
attaches the single `Master` host template to
**`groups[base_cluster_master_group][0]`** only (`cldr_hostname` +
`cluster_domain`, e.g. `pvcbase-master.cldr.internal.arpa`). Workers receive
`OZONE_DATANODE` only; OM/SCM/Recon/S3 Gateway run on that one master. When
adopting a populated cluster, **31** preserves its initialized
`ozone.service.id` and primordial node. With
`base_cluster_adopt_existing_ozone_ha: true`, an existing odd-sized SCM HA
quorum of at least three roles is retained and started together during ordered
recovery; automation never adds or removes SCM HA roles. Before First Run or
recovery start, **31** runs `configureForKerberos` and `generateCredentials`
only when the initial HDFS transition is needed, then runs
`configureAutoTlsServices` only when cluster-service TLS is not already enabled.
Ozone and other services therefore start under Kerberos + cluster TLS, not
SIMPLE + HTTP.

**Symptoms:** `ServerNotLeaderException`, SCM SafeMode with `0/N datanodes
registered`, OM/DN cert enrollment retries, `RAFT closed`, or
`Invalid domain … in CertificateSignRequest`.

**Likely causes (check in order):**

1. **CM host FQDN vs primordial id** — In CM → Hosts, the master must be
   `pvcbase-master.<cluster_domain>` matching `ozone.scm.primordial.node.id`.
   Reconcile via playbook **31** or fix host attachment; do not mix short names
   with FQDN primordial ids.
2. **SCM topology** — New clusters deploy one `STORAGE_CONTAINER_MANAGER` on
   the first `[base-masters]` host. Adopted clusters may retain an initialized
   odd-sized HA quorum (three or more) when the primordial node is a member.
   An interrupted, uninitialized cluster that has services but no roles at all is
   safely recreated from the complete cluster specification before topology
   validation. Clusters with any assigned or started role are never deleted by
   this recovery. If an interrupted cluster has other roles but is missing only
   SCM, playbook **31** adds SCM on the configured primordial/master host before
   validating topology. Even-sized, two-node, or primordial-missing SCM
   topologies fail before mutation. This explicit repair is required because the
   pinned `cloudera.cluster` v4.4.0 cluster module does not reconcile host
   templates or role assignments after a cluster already exists.
   Before deleting or creating a partial cluster, playbook **31** forces a CM
   parcel-repository refresh, reads the configured CDH repository's
   `manifest.json`, and resolves the single parcel version published for the
   configured `cdh_version` release. The manifest's numeric build is authoritative,
   avoiding stale checked-in build identifiers. A missing or ambiguous parcel,
   inaccessible manifest, or invalid archive credential therefore fails before
   cluster topology mutation.
3. **Security phase skipped** — Run **CM_TLS_KRB_LDAP** (plays **27** → **30**)
   before **31**. Starting Ozone before `configureForKerberos` /
   `configureAutoTlsServices` causes cert/Kerberos mismatches.
4. **Interrupted First Run** — Re-run **31** without deleting the cluster: it
   stops unhealthy Ozone, starts the single SCM or all preserved HA SCM roles,
   waits for `ozone admin scm roles` `LEADER`, then starts remaining Ozone roles
   (see recovery section above).
5. **Non-IANA cluster domains** — Legacy `.local` / `.internal` suffixes (former
   default `cldrsetup.local`) break Ozone/Netty hostname verification (HDDS-16034).
   Greenfield defaults use `cldr.internal.arpa`. Confirm SANs on signed certs match
   the CM host FQDN; migrate DNS or set
   `cluster_domain_skip_ozone_hostname_validation: true` only for brownfield.

**Operator checks:** SCM role logs under
`/var/log/cloudera-scm-agent/process/*-ozone-STORAGE_CONTAINER_MANAGER/`; Ratis
metadata under `/var/lib/hadoop-ozone/scm/data/` (do not delete on retry);
`ozone admin scm roles --service-id=<base_cluster_ozone_service_id>` from the
SCM host after `kinit` with the role keytab; CM → Ozone → Configuration →
`ozone.scm.primordial.node.id` and `hdfs_service`.

Playbook **31** treats playbooks **27** and **30** as prerequisites. It reads
CM's authoritative `AUTO_TLS_TYPE` and fails before cluster creation when CM
Auto-TLS is required but absent; it never calls `generateCmca`, restarts
`cloudera-scm-server`, or performs the subsequent manager/cluster-agent
certificate restart wave. Run **CM_TLS_KRB_LDAP** explicitly when CM security
must change. An already Kerberized recovery does not regenerate credentials.
The final initialization marker is written only after both CM Auto-TLS and HDFS
Kerberos report the requested enabled state.

After First Run or an actual cluster-service Auto-TLS/Kerberos transition,
playbook **31** restarts Cloudera Management Service through the CM API and
waits for the restart command. Healthy reruns and Ozone/service recovery skip
that CMS restart. The base-cluster
completion marker is not written when a required CMS restart cannot be
completed. Set `base_cluster_restart_cms_after_start: false` only when CMS
restart is intentionally managed outside this workflow.

Hue is configured with the external `hue` PostgreSQL database before cluster
startup. Playbook **31** reconciles the database settings for existing Hue
services as well as rendering them for new clusters, preventing reruns from
falling back to Hue's local SQLite database. It also installs and verifies
`psycopg2` inside Hue's parcel-managed Python virtual environment before First
Run; installing the driver only in `/usr/bin/python3` does not make it available
to Hue. The system targets are derived as `/usr/bin/python3` and
`/usr/bin/python{{ python_version }}`; playbook **31** discovers Hue's parcel
interpreter from the active CDH parcel (`lib/hue/build/env/bin/python` for
Python 3.11+ Hue, or `lib/hue/build/venvs/python{{ python_version }}` on older
layouts) instead of hardcoding a full venv path. Before invoking pip, it verifies
that the parcel interpreter itself starts. If its ELF loader reports a missing
`libpythonX.Y.so`, the play installs the matching OS runtime package
(`pythonX.Y-libs` on Red Hat family or `libpythonX.Y` on Debian family) and
rechecks the interpreter. The loader parser checks both stdout and stderr; an
unrelated interpreter failure stops with its rc/stdout/stderr instead of being
misreported as a missing libpython package. Before First Run, the play requires
the psycopg 3 binary driver in the same parcel environment and verifies both
that driver and Django's PostgreSQL backend as the `hue` account. This avoids
Hue bootstrap failures that can occur even when a standalone `psycopg2` import
succeeds. The step is rerun-safe: pip is skipped once `psycopg` imports
successfully. No Python minor version is hardcoded:
the play reads the version from the discovered parcel interpreter and invokes
that interpreter's own `-m pip` for any compatible runtime shipped by Hue.
Discovery targets the repository-resolved versioned parcel directory rather
than the mutable `CDH` symlink. Driver and backend checks run as the `hue`
service account, matching CM role execution; installation uses a `0022` umask
and a forced reinstall when import fails so incomplete or root-only packages
are repaired on rerun.

For an existing cluster, playbook **31** also detects stale Hive Metastore
catalogs whose names begin with
`cloudera_manager_metastore_canary_test_catalog_`. When found, it stops Hive,
reconciles `DBS_FK1` to `DEFERRABLE INITIALLY DEFERRED`, refuses cleanup if any
table or function belongs to a canary database, removes only CM-canary database
parameters, privileges, notification rows, database rows, and catalog rows,
then verifies that no stale canary catalog remains before cluster startup.
Deferred validation preserves the foreign key but lets Hive's `drop_catalog`
transaction batch its `CTLGS` and `DBS` deletes in either order; this prevents
each new canary run from recreating the same FK failure. Set
`base_cluster_repair_hive_canary_catalogs: false` to disable this narrowly
scoped repair. Normal Hive catalogs and databases are never selected.

For a clean base-only recreation that preserves CM, CMS, FreeIPA, ECS, and
downloaded parcels, use `rebuild-base-cluster.sh`. It previews by default:

```bash
cd ansible-playbooks
./rebuild-base-cluster.sh
```

After reviewing the cleanup targets, execute the rebuild:

```bash
./rebuild-base-cluster.sh --execute
```

The execute path first runs playbooks **27** and **30** to converge CM Auto-TLS
and KDC/account-manager integration. This happens before destructive cleanup,
so a security prerequisite failure leaves the existing cluster intact. It then
deletes the base-cluster registration and node service state, resets only the
Hive, Hue, Ranger, and Knox schemas while preserving their database
containers/login roles, and runs playbook **31**. The new cluster is configured
and verified for Kerberos before First Run, then client configuration is
refreshed and CMS is restarted. Existing initialized clusters managed by
playbook **31** receive guarded Auto-TLS/Kerberos convergence without requiring
a rebuild.

New deployments use `<deployment_name_prefix>-base-cluster` (or `base-cluster`
when the prefix is empty). When that default is unchanged, playbook **31**
adopts legacy `CDP-base-cluster` and pre-V2 `CDH-Cluster` registrations through
the same guarded host-ownership discovery. If no configured name exists,
`base_cluster_adopt_by_master_host: true`
adopts the single CM cluster containing the configured base master only when
that cluster also contains every configured base host. Multiple or partial
matches fail before mutation. Explicit custom cluster names never use these
fallbacks.

Kafka metadata is selected with `base_cluster_kafka_metadata_store`:
`Zookeeper` (the automation default) omits KRaft roles and configures Kafka's
ZooKeeper dependency, while `KRaft` assigns both `KAFKA_BROKER` and `KRAFT`
roles to base workers. Choose the mode before Kafka's first successful start;
changing an initialized Kafka service requires a supported Kafka metadata
migration. In KRaft mode, playbook **31** adds missing controller roles to
existing clusters before startup.

**ZooKeeper placement:** When `base_cluster_install_services.zookeeper` is true (default), the **Worker** host template assigns **ZooKeeper Server** to every host in `base_cluster_worker_group` (`base-workers`). Masters use the **Master** template only. Labs typically run one or three ZK servers on workers; Cloudera Manager requires at least one Server role before Stop Cluster / Deploy Client Config (including after Kerberos/KDC is enabled manually or via playbook **28**).

**Existing cluster missing ZK Server roles:** If CM shows **ZooKeeper has 0 Servers**, the cluster was usually created before host templates used CM service **types** (`ZOOKEEPER`, not `zookeeper`) or playbook **31** found the cluster already present and only started services (templates are not reapplied). Choose one:

1. **CM UI (keep data):** Cluster → **ZooKeeper** → **Instances** → **Add Role Instances** → **Server** on each `base-workers` host (or at least one worker for a lab). Start the new roles, then retry Stop Cluster / Deploy Client Config.
2. **Recreate cluster:** `99_cleanup.yml` with `cleanup_delete_base_cluster=true`, then re-run `31_setup_base_cluster.yml` on current `main` (Worker template must list `service: ZOOKEEPER`, `type: SERVER`).

Playbook **31** validates the rendered Worker template and, after create or start, fails via the CM API if zero ZooKeeper Server roles remain.

`33_setup_ecs_cluster.yml` is skipped automatically when `[ecs-masters]` / `[ecs-workers]` are empty (`ecs_deploy_enabled: auto`).

### 8. Deployment portal (optional)

```bash
ansible-playbook -i inventory.ini 10_setup_deployment_portal.yml
# Optional monitoring (or set monitoring_stack_enabled: true in all.yml for playbook 28)
MONITORING_STACK_ENABLED=true ansible-playbook -i inventory.ini 32_setup_monitoring_stack.yml
```

Ops stack runs on **ipaserver** when present (`deployment_portal_host_group: auto`), else **cldr-mngr**.

#### Run the deployment portal independently with another inventory

The portal can be bootstrapped without running the rest of the deployment pipeline. It is not tied to Terraform-generated inventory, but the inventory must provide:

- One non-empty **portal host group**. With `deployment_portal_host_group: auto`, Ansible selects `[ipaserver]` (or legacy `[ipa_server]`) when present, otherwise `[cldr-mngr]`. For any other group name, set `deployment_portal_host_group` explicitly.
- One non-empty **PostgreSQL reference group** so pgAdmin and JDBC links can be rendered. Auto-detection checks `[postgres]`, `[postgresql]`, `[db]`, then `[cldr-mngr]`. For another name, set `postgres_inventory_group`; `deployment_portal_postgres_host_group: auto` then follows it.
- `ansible_host` and `cldr_hostname` for each displayed host. Set `private_ip` when `ansible_host` is a public address; when only a private address exists, use the same value for both.
- SSH access from the Ansible controller and passwordless `sudo`/root privilege escalation on the portal host.
- `cluster_domain`, plus connection and portal settings described below.

Minimal private-only inventory:

```ini
[portal]
portal01 ansible_host=10.20.0.10 private_ip=10.20.0.10 cldr_hostname=portal01

[database]
db01 ansible_host=10.20.0.20 private_ip=10.20.0.20 cldr_hostname=db01

# Optional groups are displayed and monitored when present.
[base-masters]
master01 ansible_host=10.20.0.30 private_ip=10.20.0.30 cldr_hostname=master01

[base-workers]
worker01 ansible_host=10.20.0.31 private_ip=10.20.0.31 cldr_hostname=worker01
```

For a cloud host, put its SSH-reachable/public address in `ansible_host` and its VPC address in `private_ip`:

```ini
[portal]
portal01 ansible_host=203.0.113.10 private_ip=10.20.0.10 cldr_hostname=portal01
```

Keep secrets out of the inventory and command line. Create a local, uncommitted `portal-vars.yml`:

```yaml
cluster_domain: cldr.internal.arpa
deployment_environment: baremetal
deployment_portal_access_profile: private

deployment_portal_host_group: portal
postgres_inventory_group: database
deployment_portal_postgres_host_group: auto

deployment_portal_enabled: true
caddy_vhost_enabled: true
deployment_portal_ipa_https_enabled: true

# Set false for a portal-only run that must not install monitoring exporters
# on the other inventory hosts.
monitoring_stack_enabled: false

ansible_user: automation
ansible_ssh_private_key_file: /secure/path/cluster.pem

postgres_password: REPLACE_ME
pgadmin_default_email: admin@example.com
pgadmin_default_password: REPLACE_ME
deployment_portal_basic_auth_user: portal
deployment_portal_basic_auth_password: REPLACE_ME
```

For public/cloud URL output, use `deployment_environment: aws` (or `deployment_portal_access_profile: cloud`) and retain distinct public `ansible_host` and `private_ip` values. Optional `[ipaserver]`, `[cldr-mngr]`, `[base-masters]`, `[base-workers]`, `[ecs-masters]`, and `[ecs-workers]` groups add their corresponding URLs and role information. If `[ipaserver]` is present, it must be the real FreeIPA server because Caddy will proxy `/ipa/*` to its HTTPS listener using `cldr_hostname.cluster_domain` as TLS SNI and the HTTP `Host`.

From the repository:

```bash
cd ansible-playbooks

# Validate group names, host variables, SSH, and privilege escalation first.
ansible-inventory -i /path/to/inventory.ini -e @/secure/path/portal-vars.yml --graph
ansible all -i /path/to/inventory.ini -e @/secure/path/portal-vars.yml \
  -m ansible.builtin.ping --become

# First run: install Docker/Compose and bootstrap Caddy + pgAdmin.
./run-playbook.sh -i /path/to/inventory.ini \
  -e @/secure/path/portal-vars.yml \
  10_setup_deployment_portal.yml

# Later runs: re-render URLs, credentials, Caddy, and detected monitoring data.
# This intentionally fails if the bootstrap compose file is not already present.
./run-playbook.sh -i /path/to/inventory.ini \
  -e @/secure/path/portal-vars.yml \
  35_refresh_deployment_portal.yml
```

`run-playbook.sh` installs the collections from `requirements.yml` when needed. Direct `ansible-playbook` execution also works because the playbooks import `ensure_collections.yml`. The portal host needs outbound access to the Docker repository, Docker Hub, and (if the packaged Compose plugin is unavailable) GitHub or PyPI. When Caddy is colocated with FreeIPA, HTTP/HTTPS default to **81/9443** because IPA Apache owns 80/443 and Dogtag PKI commonly owns 8443-8445. When `deployment_portal_host_group` selects a non-IPA dedicated proxy, the defaults are standard **80/443**. Explicit `deployment_portal_http_port` and `deployment_portal_ipa_https_port` values override this selection; the playbook checks that the effective HTTPS port is available before starting Compose. Allow both effective ports from portal users; allow `deployment_portal_pgadmin_host_port` (default **5050**) only when direct pgAdmin access is wanted. If monitoring is enabled, also account for the monitoring ports documented below.

After bootstrap, verify `http://<portal-host>:81/`, then inspect the generated files and containers on the portal host:

```bash
sudo docker compose -f /opt/cldr-deployment-portal/docker-compose.yml ps
sudo docker logs cldr-portal-caddy --tail 100
sudo sed -n '1,220p' /opt/cldr-deployment-portal/Caddyfile
```

**AWS (public IP):** Jenkins and browsers on the internet use `http://<ops-public-ip>:81/`; hosts inside the VPC can use `http://<ops-private-ip>:81/`. The generated index lists both. Optional vhosts are disabled by default; `caddy_vhost_dns_mode: classic_nipio` provides dashed-IP hostnames without owned wildcard DNS when enabled. Playbook 28 fails fast if Caddy does not respond on `http://127.0.0.1:<deployment_portal_http_port> (default 81)/` on the ops host.

**Caddy FreeIPA vhost:** When `[ipaserver]` is present, the modern UI link is `https://ipa.<ops-ip-dashed>.<base>:9443/ipa/modern-ui/`; the IP slug, DNS suffix, and port come from the normal Caddy URL facts (no AWS region, IP, or domain is hardcoded). Its HTTP `:81` vhost redirects to HTTPS. Caddy uses its persistent internal CA because ports 80/443 are already owned by FreeIPA Apache and 8443-8445 are reserved for Dogtag PKI on the default ops host. Download `/downloads/caddy-root-ca.crt` after portal login and trust it in the operator browser/OS once. Caddy connects over **HTTPS** to the IPA inventory address (`private_ip`, then `ansible_host`) so its container does not need to resolve the IPA DNS zone, while using the IPA FQDN for TLS SNI and **`Host`**. The shared IPA proxy route remains mounted on the direct-IP HTTP listener at `http://<ops-public-or-private-ip>:81/ipa/...` as a fallback. That fallback removes the upstream cookie's `Secure` attribute; the preferred HTTPS vhost retains it. Path matchers set IPA’s required HTTPS `Referer`, disable JSON compression through the proxy, and rewrite upstream redirects/cookie domains. **`GET /ipa/session/login_kerberos` → 401** is expected when **`ipa_httpd_disable_browser_krb_negotiate: true`** — use password login. Optional **`deployment_portal_ipa_httpd_proxy_enabled: true`** adds Apache **`mod_substitute`** on UI paths only (not `/ipa/json`).

**CM and FreeIPA CA locations and email artifacts:** Jenkins
`collect-ca-bundles.sh` writes `jenkins/artifacts/ca-bundles.txt` and attaches
the reachable public certificates to the normal build email. The FreeIPA CA is
authoritative on the `[ipaserver]` host at `/etc/ipa/ca.crt`. The CM Auto-TLS
CA PEM is available on `cldr-mngr` at
`/var/lib/cloudera-scm-agent/agent-cert/cm-auto-in_cluster_ca_cert.pem`.
Jenkins attaches them as `freeipa-ca.crt` and `cm-autotls-ca.crt`, and also
builds `cm-ipa-ca-bundle.pem` for clients that must trust both PKIs. Manual
retrieval examples:

```bash
scp root@<ipaserver>:/etc/ipa/ca.crt freeipa-ca.crt
scp root@<cldr-mngr>:/var/lib/cloudera-scm-agent/agent-cert/cm-auto-in_cluster_ca_cert.pem cm-autotls-ca.crt
cat cm-autotls-ca.crt freeipa-ca.crt > cm-ipa-ca-bundle.pem
```

Only public certificates are attached; CA private keys are never copied or
emailed.

**IPA Apache behind Caddy (ipaserver, opt-in):** Default **`deployment_portal_ipa_httpd_proxy_enabled: false`** — no ipaserver httpd edits; ops Caddy reverse-proxies HTTPS to the ipaserver inventory address on port 443. Jenkins **PORTAL** and playbook **16** run **`remove_ipa_httpd_caddy_proxy_on_ipaserver.yml`** (absent **`zz-ipa-caddy-proxy.conf`**, revert **`ipa-rewrite`** Caddy markers, **`systemctl reload httpd`** when changed). When the flag is **true**, the same entry points run **`configure_ipa_httpd_behind_caddy.yml`** (`mod_substitute` on UI paths only, **`ipa-rewrite`** patches, **`apachectl configtest`**, httpd reload — not **`ipactl restart`**). Manual check: `apachectl configtest && systemctl reload httpd`.

### Jenkins **PORTAL** and **IDENTITY** rerun — config and automatic restarts

| Jenkins stage | Playbooks (phase) | Kerberos / IPA / httpd config | Automatic service actions |
|---|---|---|---|
| **PORTAL** | `10_setup_deployment_portal.yml` (+ optional `35_refresh` at end of later phases) | Re-renders Caddy, portal index, pgAdmin compose; **`manage_ipa_httpd_caddy_proxy_on_ipaserver.yml`** (Caddy proxy snippets per flag + **`zz-ipa-disable-browser-krb.conf`** when **`ipa_httpd_disable_browser_krb_negotiate`**) | **Caddy** **force-recreate** when templates change; **httpd reload** when ipaserver httpd snippets change |
| **IDENTITY** | Phase 2: `11_identity_setup.yml` → **`12_setup_freeipa_server.yml`** (ipaserver) + **`16_setup_identity_client.yml`** (`all:!ipaserver` clients); ends with **`35_refresh`** when portal refresh is enabled | **`12` / `16`:** on every enrolled host, keep FreeIPA's main-file KEYRING **`default_ccache_name`** commented, remove the active default from **`/etc/krb5.conf.d/kcm_default_ccache`**, and set SSSD **`krb5_ccname_template=FILE:/tmp/krb5cc_%U_XXXXXX`**, matching Community Edition. **`join_freeipa_client`** reapplies this after enrollment. Also manages `/etc/krb5.conf.d/ansible-ccache-note.conf`, encryption types, and **`sync_ipa_httpd_caddy_proxy_state_on_ipaserver.yml`** | **`ipactl`** / **SSSD** restart only when the corresponding Kerberos policy changes. **`ipa-client-install`** uses Kerberos, not an unauthenticated **`/ipa/json`** probe. Ansible **`ipa`/`kinit`** use **`KRB5CCNAME=FILE:{{ ipa_kerberos_ccache_path }}`** only. Portal index refresh is not a substitute for **PORTAL** Caddy compose |

**Operator takeaway:** Re-run **IDENTITY** to push fleet **`ansible-ccache-note.conf`**, refresh FreeIPA server krb5 snippets (with **`ipactl restart`** when enctypes change), and re-enroll or verify clients. Re-run **PORTAL** for Caddy/portal stack updates; by default Ansible **removes** legacy ipaserver **`zz-ipa-caddy-proxy.conf`** and reloads **httpd** when needed. Set **`deployment_portal_ipa_httpd_proxy_enabled: true`** only when you need Apache HTML rewrites on ipaserver.

**IPA Web UI — password/form login:** By default **`ipa_httpd_disable_browser_krb_negotiate: true`** installs **`/etc/httpd/conf.d/zz-ipa-disable-browser-krb.conf`** on **ipaserver** with narrow `LocationMatch` blocks for `/ipa/json`, `/ipa/xml`, and selected `/ipa/session/*` Kerberos routes. Static `/ipa/ui/` and `/ipa/modern-ui/` remain public so their password login applications can render. Do not replace this with a broad `<Location /ipa>` or `SetEnvIf Request_URI "^/ipa(/|$)"`; both have regressed the modern UI to the generic “obtain Kerberos tickets” 401 page. The password form posts through `/ipa/session/login_password` with the IPA FQDN as TLS SNI/`Host`, the required `Referer`, and rewritten session cookie domain. **`ipa` CLI**, **`ipa-client-install`**, keytabs, KDC, and direct service Kerberos remain enabled and continue sending Kerberos credentials proactively.

Run the deterministic regression with `./jenkins/scripts/test-deployment-portal-quicklinks-freeipa.sh`. For a deployed environment, trust the downloaded Caddy root CA in the host trust store or pass `FREEIPA_CA_CERT=/path/to/caddy-root-ca.crt`, then verify the real proxy, form POST, session cookie, and Kerberos endpoint routing with `FREEIPA_MODERN_URL=https://ipa.<slug>.<base>:9443/ipa/modern-ui/ FREEIPA_USERNAME=admin FREEIPA_LOGIN_SECRET='<login-credential>' ./jenkins/scripts/test-freeipa-browser-login-live.sh`. The live test keeps TLS verification enabled. The repository test cannot replace final visual browser confirmation that the packaged JavaScript application renders correctly.

**Portal service links:** Portal refresh rebuilds Quick open links for services that CM already reports as deployed; selecting a future service in inventory does not make its URL mandatory during the first fresh run. The optional CM database probe never fails a fresh or partially built deployment. After a later `PORTAL` rerun, deployed Runtime services such as HDFS, Hive, Hue, Ranger, Knox, Ozone, YARN, HBase, Atlas, Impala, and Solr appear automatically. Quick open and the detailed URL catalog are split into **Platform administration**, **Monitoring**, **Runtime base cluster**, **ECS platform**, and **ECS Data Services** groups, and empty undeployed groups remain absent. After ECS exists, the same probe resolves the current numeric ECS service ID, with the explicit override, CM API/redirect discovery, and the durable cache retained only when the authoritative probe is unavailable. Kubernetes Workloads and Longhorn are rendered only with valid `/cmf/services/<numeric-service-id>/...` paths; `/cmf/serviceRedirect/ecs/...` child paths are not valid. Radar appears only after Kubernetes confirms its deployment. CDW, CDE, Cloudera AI Workbench, and Model Registry links use persisted provisioned URLs when available, with deterministic ECS-console fallbacks only for a previously deployed ECS/Data Services catalog.

Monitoring navigation remains enabled by default with `deployment_portal_show_monitoring_links: true`, so Grafana, Prometheus, Alertmanager, and cAdvisor stay visible on the portal during a `PORTAL`-only rerun.

### Portal service catalog and operator screenshots

The portal Quick open catalog mirrors these operator surfaces. Runtime links are generated from `base_cluster_install_services`; ECS Workloads and Longhorn use the numeric CM `ecs` service path; CDW, CDE, Cloudera AI Workbench, and Model Registry use their provisioned or Control Plane routes. The detailed sections use aligned Service / Purpose / Access URL tables so long public, private, and FQDN alternatives wrap without shifting the service label.

| Service group | Portal links | Operator use |
|---|---|---|
| Runtime storage and compute | HDFS NameNode, Ozone Recon, YARN ResourceManager, HBase Master, Impala debug UI | Capacity, jobs, storage health, regions, and query diagnostics |
| Runtime SQL and governance | Hive through Knox, Hue direct/Knox, Atlas, Ranger direct/Knox, Solr Admin | SQL access, metadata, authorization policy, audits, and search |
| Runtime gateway | Knox Gateway | Authenticated CDP proxy entry point for supported Runtime services |
| Runtime services managed in CM | ZooKeeper, Tez, Spark3, Kafka, Iceberg Replication, Metering V2, and Core Settings | Service health, configuration, roles, commands, and charts remain available from the Cloudera Manager tile |
| ECS platform | ECS Control Plane, Kubernetes UI / ECS Workloads, Longhorn UI, optional Radar | Data Service launch, Kubernetes workload inspection, persistent-volume health, and read-only cluster operations |
| ECS Data Services | CDW, CDE, Cloudera AI Workbench, and optional Model Registry | Warehouse, engineering, machine-learning, and model-governance entry points |
| Monitoring | Grafana, Prometheus, Alertmanager, cAdvisor, blackbox exporter, node exporter, and process exporter | Dashboards, metrics and targets, alert routing, container metrics, endpoint probes, host metrics, and process metrics |
| Platform administration | Cloudera Manager, FreeIPA modern/legacy UI, pgAdmin, and Deployment Portal | Cluster administration, identity, database administration, credentials, downloads, and consolidated access |

Use these placeholder-based examples when validating generated links. Replace angle-bracket values with the deployment's inventory or portal values; keep the shown route prefixes.

| Service | Example URL |
|---|---|
| Deployment Portal | `http://<ops-public-ip>:81/` |
| Cloudera Manager | `https://<cm-public-ip>:7183/` |
| FreeIPA modern / legacy | `https://ipaserver.<cluster-domain>/ipa/modern-ui/login` / `https://ipaserver.<cluster-domain>/ipa/ui/` |
| pgAdmin | `http://<ops-public-ip>:5050/` |
| Grafana / Prometheus / Alertmanager | `http://<ops-public-ip>:3000/grafana/` / `http://<ops-public-ip>:9090/prometheus/` / `http://<ops-public-ip>:9093/alertmanager/` |
| cAdvisor | `http://<ops-public-ip>:8089/` |
| Radar, when enabled | `https://radar.<portal-vhost-base>/` |
| ECS Control Plane | `https://console-cdp.apps.<cluster-domain>/` |
| Kubernetes UI / ECS Workloads | `https://<cm-public-ip>:7183/cmf/services/<numeric-ecs-service-id>/ecsWebUI/#/workloads?namespace=all` |
| Longhorn UI | `https://<cm-public-ip>:7183/cmf/services/<numeric-ecs-service-id>/longhorn/` |
| CDW / CDE / AI Workbench | `https://console-cdp.apps.<cluster-domain>/dw/` / `.../dex/` / `.../ml/` |
| Model Registry | `https://model-registry.apps.<cluster-domain>/` |
| Knox Gateway | `https://<base-master-fqdn>:8443/gateway/homepage/home` |
| HDFS / Hive / YARN through Knox | `https://<base-master-fqdn>:8443/gateway/cdp-proxy/hdfs/` / `.../hive/` / `.../yarn/` |
| Hue / Ranger direct | `http://<base-master-fqdn>:8888/` / `http://<base-master-fqdn>:6182/` |

**Cloudera Manager — Runtime health and service charts**

![Cloudera Manager Runtime service health and charts](images/cm-runtime-services-health.png)

**Cloudera Manager — remaining Runtime services and ECS cluster**

![Cloudera Manager Runtime services and ECS cluster](images/cm-runtime-ecs-services.png)

**ECS Control Plane — Data Warehouse, Data Engineering, and Cloudera AI**

![ECS Control Plane service catalog](images/ecs-control-plane-console.png)

**Kubernetes UI / ECS Workloads**

![Kubernetes Workloads UI hosted by the CM ECS service](images/ecs-kubernetes-workloads-ui.png)

**Longhorn storage UI**

![Longhorn storage dashboard hosted by the CM ECS service](images/ecs-longhorn-ui.png)

**Where to open the UI:** **`https://ipa.<ops-ip-dashed>.<base>:9443/ipa/modern-ui/`** (Caddy on ops; trust the downloadable Caddy root CA first) or **`https://ipaserver.<domain>/ipa/ui/`** (direct legacy UI; resolve via lab DNS or `/etc/hosts`). Set **`ipa_httpd_disable_browser_krb_negotiate: false`** only if you need browser Kerberos SSO on the direct **ipaserver** FQDN (stock `ipa.conf` GSSAPI).

**IPA modern UI — HTTP 401 / “obtain Kerberos tickets”:** First check `test -f /usr/share/ipa/modern-ui/index.html`. If absent, that FreeIPA build supports only `/ipa/ui/`; a request to `/ipa/modern-ui/` falls through to protected `/ipa` and returns the generic Kerberos 401 page. If the file exists, a 401 means an Apache override protected the static application itself; re-run **`12_setup_freeipa_server.yml`** or Jenkins **PORTAL**/**IDENTITY** to replace the legacy broad `zz-ipa-disable-browser-krb.conf` and reload httpd. A 401 from **`/ipa/session/login_kerberos`** remains expected when password login is selected. On the Caddy hostname there is no matching **`HTTP/ipa.<slug>…`** service principal. **`deployment_portal_ipa_httpd_proxy_enabled: true`** only rewrites embedded FQDNs in HTML. **`ensure_krb5_default_ccache_commented.yml`** applies the same no-KCM/SSSD-FILE policy on ipaserver and enrolled clients; automation uses explicit **`KRB5CCNAME=FILE:…`**.

**Kerberos `kinit` / `klist` by host role (Ansible FILE ccache only):** On every enrolled host, **`ensure_krb5_default_ccache_commented.yml`** comments the main KEYRING default, removes the KCM drop-in default, and configures SSSD FILE caches; that is cache policy, not ticket acquisition. **ipaserver:** **`12_setup_freeipa_server.yml`**, **`14_setup_dns_records.yml`**, and **`19_setup_wildcard.yml`** import **`ensure_ipa_kerberos_ticket_with_klist.yml`** (host keytab first when **`/etc/ipa/default.conf`** exists, admin password fallback, **`klist -e`** logged). **cldr-mngr and workers** (`identity_client_hosts` = **`all:!ipaserver`**): **`16_setup_identity_client.yml`** → **`join_freeipa_client.yml`** uses the same FILE ccache pattern for **`ipa ping`**; admin password **`kinit` runs only when no ticket and host keytab **`kinit` failed** — not a fleet-wide admin password step on every worker.

**Running Ansible from ipaserver:** Playbook **06** copies an operator inventory, SSH key, and Ansible configuration to `/root`. Unlike the Jenkins/controller inventory, `/root/inventory.ini` rewrites each `ansible_host` to its `private_ip`, because connections originating inside the VPC should not hairpin through public addresses. `/root/ansible.cfg` selects that inventory and `/root/sshkey.pem`, and suppresses warnings for the established hyphenated group names. After rerunning **PREREQS**, root can run commands directly, for example `ansible cm-node -b -m ping`.

**Existing FreeIPA domain protection and stale DNS cleanup:** Brownfield runs read
`/etc/ipa/default.conf` from the configured IPA server before changing hostnames,
DNS, wildcard records, or portal links. If the installed domain differs from
`ipaserver_domain`, the run fails before mutation. Use the installed domain in
`ANSIBLE_GROUP_VARS_YAML`; changing an existing IPA realm/domain is a migration,
not a rerun. To clean records accidentally created under a wrong domain while
preserving the installed zone, run the identity flow once with:

```yaml
ipaserver_domain: cldrsetup.local
cluster_domain_skip_ozone_hostname_validation: true
ipa_dns_cleanup_stale_domain: cldr.internal.arpa
ipa_dns_cleanup_stale_domain_confirm: true
```

Playbook **14** removes only matching inventory-host A/PTR values from the stale
domain and recreates correct PTR values. Playbook **19** removes the stale ECS
wildcard value and ensures `*.apps.<installed-domain>` points to the ECS master
private IP. The stale forward zone itself is not deleted automatically.

For manual repair on the IPA server, use the repository utility. Review its
derived host map in dry-run mode before applying:

```bash
cd ansible-playbooks
sudo ./fix-ipa-dns-domain.sh \
  --good-domain cldrsetup.local \
  --bad-domain cldr.internal.arpa

sudo ./fix-ipa-dns-domain.sh \
  --good-domain cldrsetup.local \
  --bad-domain cldr.internal.arpa \
  --apply \
  --delete-stale-zone
```

The utility requires an IPA admin Kerberos ticket (and prompts with `kinit admin`
when needed). It reconciles known inventory A/PTR records and the ECS wildcard,
but intentionally does not delete host principals or re-enroll clients.

**Auto-TLS reports `/etc/ipa/ca.crt` missing:** FreeIPA trust is optional for `generateCmca`; CM Auto-TLS can use its own generated CA. When `use_freeipa_for_crt_mgmt=true`, automation first checks cldr-mngr and then tries to copy the authoritative CA from the inventory `ipaserver`. If neither has a non-empty CA file, playbook **27** warns and continues without `trustedCaCerts` instead of blocking Auto-TLS. The **IDENTITY** phase remains strict: every FreeIPA client must have the remote FQDN, non-empty `/etc/ipa/default.conf` and CA bundle, `/etc/krb5.keytab`, the matching `host/<fqdn>@REALM` principal, host-keytab `kinit`, and authenticated `ipa ping`. Rerun **IDENTITY** before LDAP/Kerberos integration to repair the current IPA deployment.

**`ipa-client-install` / `zlib.error` on `/ipa/json` schema RPC** (log shows session cookie OK, then `invalid code lengths set`): **`ipa-client-install`** talks to **`https://ipaserver.<domain>/ipa/json`** on the IPA server (not the Caddy `:81` UI vhost). A broken **`zz-ipa-caddy-proxy.conf`** that runs **`mod_substitute`** on **`application/json`** under **`/ipa`** corrupts **gzip** JSON-RPC bodies. From a failing worker (replace FQDNs):

```bash
IPA=ipaserver.cldr.internal.arpa
# Use the IPA server FQDN (not https://localhost) — ipa-client-install does. localhost with TLS often 301s to http://<FQDN>/ipa/... (HTML if followed).
# Direct HTTPS to IPA — expect HTTP 401 (or 200) with Content-Encoding: gzip; body must gunzip (not HTML starting with <!)
curl -vk -H 'Accept-Encoding: gzip' -H 'Content-Type: application/json' \
  -d '{"method":"ping","params":[[],{}],"id":0}' "https://${IPA}/ipa/json" -o /tmp/ipa.json.gz
python3 -c "import gzip; gzip.decompress(open('/tmp/ipa.json.gz','rb').read()); print('gzip OK')"
# Through Caddy IPA vhost (optional): compare with Host header to ipa.<ops-ip-dashed>.<base>
curl -v -H 'Host: ipa.<ops-ip-dashed>.nip.io' -H 'Accept-Encoding: gzip' \
  -H 'Content-Type: application/json' -d '{"method":"ping","params":[[],{}],"id":0}' \
  "http://<ops-ip>:81/ipa/json" -o /tmp/ipa-via-caddy.gz
```

On **ipaserver**, remove or fix a stale **`zz-ipa-caddy-proxy.conf`** (SUBSTITUTE only on **`/ipa/ui`** and **`/ipa/modern-ui`**, not **`/ipa/json`**); **`apachectl configtest && systemctl reload httpd`**. To apply the managed snippet, set **`deployment_portal_ipa_httpd_proxy_enabled: true`** and re-run Jenkins **PORTAL** or playbook **16** (Ansible then POST-probes **`/ipa/json`** for HTML after httpd rewrites). **Default play 16** does **not** probe **`/ipa/json`**: unauthenticated requests often return **401 `text/html`** on stock IPA even after **`zz-ipa-caddy-proxy.conf`** cleanup — that is **not** proof of gzip corruption; **`ipa-client-install`** authenticates with Kerberos. Use the **`curl`** / **`gzip OK`** check above when diagnosing **`zlib.error`**. Re-run **`16_setup_identity_client.yml --limit <host>`** after ipaserver is healthy.

**Recovery after a failed client enroll (e.g. pvcecs-worker4, gzip fixed on ipaserver):**

1. On the worker: `test -f /etc/ipa/default.conf && echo enrolled || echo not enrolled`; `ls -la /var/lib/ipa-client/sysrestore/ 2>/dev/null`; `tail -50 /var/log/ipaclient-install.log`.
2. Verify JSON-RPC gzip from the worker (replace domain): run the **`curl`** / **`python3 -c "import gzip; ..."`** block above against **`https://ipaserver.<domain>/ipa/json`** — must print **`gzip OK`** after the httpd fix.
3. **Uninstall before retry?** **No** when **`default.conf` is absent** and **`/var/lib/ipa-client/sysrestore/`** has only an empty directory (RPM layout) — re-run playbook **16** only. **Yes** (or let playbook **16** do it) when **`default.conf` is absent** but **`sysrestore.index`** or **`sysrestore.state`** remains from a failed run (the installer may report *IPA client is already configured*). A lone **`/etc/ipa/ca.crt`** is diagnosed as incomplete state but does not invoke uninstall because no client sysrestore transaction exists. Manual: `ipa-client-install --uninstall --unattended` as **root** on the worker. Playbook **16** (`join_freeipa_client.yml`) runs that uninstall automatically when sysrestore markers are detected.
4. **Optional preflight:** **`ipa_client_preflight_enabled`** defaults to **`false`** in `group_vars/all.yml`. When **`true`**, playbook **16** runs hostname/DNS **`getent`** asserts on hosts without **`default.conf`** before **`ipa-client-install`**. There is no HTTPS **`/ipa/json`** probe (removed — it failed every enrolling host when ipaserver httpd was misconfigured; use the **`curl`** gzip check above instead). Failed installs still surface **`/var/log/ipaclient-install.log`** via **`join_freeipa_client.yml`**.
5. Re-run: `cd ansible-playbooks && ansible-playbook -i inventory.ini 16_setup_identity_client.yml --limit pvcecs-worker4` (set **`ANSIBLE_PRIVATE_KEY`** or key in playbook dir). After a gzip fix, you do **not** need to uninstall on workers that already have **`/etc/ipa/default.conf`** (they skip install).

**Cloudera Manager (not via Caddy):** Use direct **`https://<cldr-mngr-fqdn>:7183`** (or `:7180` before Auto-TLS) from browsers and Jenkins Tier **B**. Caddy on the ops host serves portal, pgAdmin, monitoring, and IPA only. Optional `cm_external_url` sets a custom published CM URL in portal facts; it does not configure Caddy.

**ECS console (not via Caddy):** Published console URL is **`https://<ecs_console_host_prefix>.<ecs_app_domain>`** (default prefix **`console-cdp`**; `ecs_control_plane_url_effective`). Override with `ecs_control_plane_url` when needed. CM `app_domain` and embedded-control-plane `ApplicationDomain` use the parent **`ecs_application_domain`**; ECS adds the `apps.` label represented by `ecs_app_domain`.

**Radar Kubernetes dashboard:** Playbook **33** installs Radar after ECS and
playbook **38** reconciles it independently. The direct
`http://radar.<ecs_app_domain>` ingress is restricted to the ops host and ECS
master. When the deployment portal and portal authentication are enabled, the normal
operator URL is the authenticated Caddy HTTPS vhost shown by the portal after
playbook **35**. Radar's dedicated vhost is rendered even when the optional
general `caddy_vhost_enabled` switch is off; the portal never publishes the
source-IP-restricted direct ingress as a browser link. Nginx requires the same
Basic Auth credentials as the portal. This avoids
relying on client-IP allowlisting because RKE2 ingress can SNAT requests to a
cluster address that is identical for Caddy and direct clients.
Otherwise Radar installation
continues without failing ECS completion and reports the restricted
`kubectl port-forward` access method. Installation verifies `/api/health`
through the Kubernetes API Service proxy. Radar defaults to
read-only RBAC: no Secret
reads, Helm writes, pod exec, port-forward, self-upgrade, usage reporting, or
MCP. By default, the same reconciliation installs pinned OpenCost without its
UI, MCP server, or bundled Prometheus. OpenCost uses the existing
`infra-prometheus` Operator service and receives the live ServiceMonitor
selector label. Reconciliation waits until `node_total_hourly_cost` is
queryable before installing Radar against that same in-cluster backend, so Cost
Insights does not report success with an empty data source. Set
`ecs_opencost_enabled: false` to opt out. With OpenCost disabled, a blank
`ecs_radar_prometheus_url` uses the ops-host Prometheus when monitoring is
enabled, including the `/prometheus` route prefix when general Caddy vhosts are
disabled, then falls back to Radar discovery.

**Radar and Cost Insights verification/recovery:** The implemented flow covers
the failures encountered during deployment:

- A direct Radar ingress `403` must not be repaired with source-IP allowlisting.
  RKE2 ingress can SNAT both Caddy and browser traffic to the same cluster IP.
  The automation creates `radar-basic-auth` from the portal credentials and
  configures nginx Basic Auth instead.
- A loopback HTTPS probe must preserve the Radar hostname for TLS SNI. Use the
  portal task's `curl --resolve` pattern rather than probing
  `https://127.0.0.1:9443/`.
- The ops-host Prometheus root may return `404`; its routed endpoint is
  `/prometheus`. OpenCost-enabled reconciliation instead uses the verified
  in-cluster `infra-prometheus-operator-prometheus` service directly.
- A healthy Prometheus connection alone does not populate Cost Insights.
  `node_total_hourly_cost` must exist in the PromQL backend. Playbook **38**
  discovers the live Prometheus `serviceMonitorSelector`, installs pinned
  OpenCost, and fails if that metric remains empty.

Verify the reconciled resources from an ECS master:

```bash
K=/var/lib/rancher/rke2/bin/kubectl
C=/etc/rancher/rke2/rke2.yaml

sudo "$K" --kubeconfig "$C" -n opencost get pods,service,servicemonitor
sudo "$K" --kubeconfig "$C" -n radar get pods,service,ingress
sudo "$K" --kubeconfig "$C" get --raw \
  '/api/v1/namespaces/infra-prometheus/services/http:infra-prometheus-operator-prometheus:9090/proxy/api/v1/query?query=node_total_hourly_cost'
```

The Prometheus response must have `status: "success"` and a non-empty
`data.result`. If the result is empty, inspect the ServiceMonitor label and
Prometheus target before changing Radar:

```bash
sudo "$K" --kubeconfig "$C" -n infra-prometheus get prometheus \
  -o 'jsonpath={.items[0].spec.serviceMonitorSelector.matchLabels.release}{"\n"}'
sudo "$K" --kubeconfig "$C" -n opencost get servicemonitor opencost \
  -o 'jsonpath={.metadata.labels.release}{"\n"}'
```

Both labels must match. Re-run `38_setup_ecs_radar.yml` to reconcile OpenCost,
wait for cost metrics, and update Radar atomically.

**CDE creator identity:** Fresh private-cloud CDE creation must run with a
human `:user:` CRN because CDE copies the workload username into a Kubernetes
Owner label; machine-user names contain `/` and are invalid label values.
Automation prefers `ecs_cde_creator_crn`, then the LDAP-admin CRN from the
current run, and finally resolves the existing IAM user whose email matches
`ecs_ldap_admin_email`. Set `ecs_cde_creator_crn` only when a different human
creator is required. Model Registry uses the same resolver with
`ecs_model_registry_creator_crn`, preventing the same missing-fact failure.

**Private-console and CDE runtime compatibility:** Exact DWX requests first
call `/authenticate/login` without following its redirect, retain the initial
cookie, read the redirected local account ID, and only then post credentials
to `/authenticate/callback/local`. The callback form contains only `username`
and `password`, matching the private ECS login contract. The default identity
is the FreeIPA administrator (`ipaadmin_principal`), which is the local private
console identity. Posting directly to the callback or using another IAM/LDAP
identity can redirect back to the JavaScript challenge page with no session
token.

CDE 1.27 displays Spark 3.5.4, but its legacy private `createVc` schema accepts
only enums through `SPARK3_3` and cannot infer the 3.5.4 runtime catalog.
Virtual Cluster creation therefore follows the private `/dex` console
contract: it lists `/dex/api/v1/runtime-catalog`, selects the applicable
security-hardened catalog, and posts `runtimeCatalogID` with the private-cloud
resource fields to `/dex/api/v1/cluster/<clusterId>/instance`. Configure the
requested Spark version with `ecs_cde_virtual_cluster_spark_version`, or pin an
exact catalog through `ecs_cde_virtual_cluster_runtime_catalog_id`.

The deployment default is Runtime 7.3.5. The
`ecs_cde_virtual_cluster_allow_next_patch_catalog` compatibility switch permits
only an exact one-patch, same-major/minor fallback. If the installed Data
Services catalog trails by more than one patch, pin a compatible catalog with
`ecs_cde_virtual_cluster_runtime_catalog_id` or upgrade Data Services; the
automation does not permit larger or cross-line Runtime mismatches.

**Bare metal / private network (no public IP):** Set `deployment_environment: baremetal` (or `deployment_portal_access_profile: private`). The portal index shows only private-network URLs — typically `http://<ops-fqdn>:81/` when `deployment_portal_prefer_fqdn_urls: true`, or `http://<management-ip>:81/` otherwise. pgAdmin stays on port `5050` on the same ops host; database is **cldr-mngr** PostgreSQL. Caddy lab hostnames use the ops management IP (often `caddy_vhost_dns_mode: flat` with IPA/AD DNS).

**Node URL display:** Whenever a portal web or JDBC endpoint uses an inventory node FQDN under `cluster_domain`, the portal shows the FQDN first, followed by distinct clickable public-IP and private-IP web alternatives or copyable JDBC alternatives in parentheses. Paths, schemes, and ports are preserved; Caddy lab hostnames remain unpaired because their DNS name already encodes or resolves to the intended edge address.

**Portal section ownership:** Quick-open cards provide navigation without repeating URL text, followed by a compact CM/CDP Runtime/CDS version strip. Network access shows addressing/profile facts, the Caddy section shows DNS/routing configuration, and platform sections own their detailed URLs. Operator credential tables include one bundled access column: Caddy or FQDN first, then available public-IP and private-IP alternatives; PostgreSQL uses the equivalent JDBC format.

**Portal PEM downloads:** The host-login PEM is the preferred download. When the resolved Auto-TLS key has identical file content, it is omitted even if it was discovered under a different path or filename; a second Auto-TLS download is shown only for a genuinely distinct key.

**Portal controls:** Successful HTTP Basic authentication to `/downloads/*` sets a portal marker so the header changes from **Login** to **Logout**. Operator credentials are loaded from the protected `/downloads/operator-access.html` fragment only after login; before login the panel shows a sign-in message and PEM download controls are replaced by a login action. Logout clears the marker, protected content, browser site data where supported, and sends an invalid Basic credential before returning home. Because HTTP Basic credentials are browser-managed, a browser may retain them until the tab or browser closes even though the portal immediately returns to its logged-out UI. The portal also provides quick-service filtering (`/` focuses it and `Esc` clears it), copy buttons for rendered commands, expand/collapse-all controls, a scroll-progress indicator, and fixed jump-to-top/jump-to-bottom buttons.

**Operator access hub:** After `10_setup_deployment_portal.yml` or `35_refresh_deployment_portal.yml`, the index includes an **Operator access — credentials & downloads** panel when `deployment_portal_expose_credentials: true` (default). See [Deployment portal default credentials](#deployment-portal-default-credentials) below for downloads auth, `operator-credentials.json`, lab defaults, and overrides.

#### Deployment portal default credentials

Operators use the deployment portal index on the ops host (`http://<ops>:81/` by default). The **index HTML stays unauthenticated** (Ansible Tier A verify), but it does not embed operator secrets when HTTP Basic auth is enabled. After login, the browser loads the protected Operator access fragment from **`/downloads/operator-access.html`**. PEMs and the JSON bundle remain under **`/downloads/`**.

| Surface | Path / UI | Authentication |
|---------|-----------|----------------|
| Portal index | `:81/` | None |
| Operator access panel | Collapsible section on the index; content loaded from `/downloads/operator-access.html` | Portal session login when enabled; otherwise lab/trusted networks only |
| SSH PEMs, JSON bundle | `/downloads/ssh/*`, `/downloads/operator-credentials.json` | Revocable portal session when `deployment_portal_basic_auth_enabled: true` (default) |

**Downloads session authentication** applies to **`/downloads/*` only** (not the index). Username: `deployment_portal_basic_auth_user` (default `portal`). Password: `deployment_portal_basic_auth_password` (default resolves to **`postgres_password`** — lab value `postgres`). Caddy verifies the password only at `/api/login`; the private `cldr-portal-auth` sidecar issues an opaque `HttpOnly` cookie and keeps the active-session registry in memory.

**Portal header Login** opens **`/login.html`** rather than the browser Basic Auth prompt. Successful login returns to the portal (or to the originally requested protected download). **Logout** calls the session service, removes the token from its server-side registry, expires the cookie, and returns to the unauthenticated panel. Reusing the old cookie after logout returns `401` or redirects to login. Sessions also expire after `deployment_portal_session_ttl_seconds` (default 8 hours), and all sessions are invalidated when the auth container restarts.

**Operator access panel** mirrors Ansible at sync time: Cloudera Manager (`cm_admin_user` / `cm_admin_pass`), PostgreSQL and pgAdmin, FreeIPA or AD join when configured, Grafana/Prometheus paths when monitoring is enabled, optional Ranger/Knox/Hue/ECS/Jenkins rows from the same vars as playbooks. FreeIPA quick-open renders distinct modern (`/ipa/modern-ui/login`) and legacy (`/ipa/ui/`) tiles for both direct and Caddy-vhost access. The Cloudera Manager quick-open tile uses the public IP HTTPS URL for cloud access profiles and the cluster FQDN for private access. The cAdvisor quick-open tile uses its dedicated host port (`monitoring_cadvisor_host_port`, default `8089`) unless a cAdvisor Caddy vhost is explicitly enabled; it does not reuse the deployment portal path URL. Nothing is stored in git; re-run `35_refresh_deployment_portal.yml` after changes.

Grafana's provisioned Prometheus and Alertmanager datasource URLs include the services' configured route prefixes when Caddy path routing is active (`/prometheus` and `/alertmanager`). Prometheus self-scraping, Alertmanager delivery, and internal blackbox probes use the same prefixes; the Cloudera Manager UI probe uses HTTPS port `7183`, never HTTPS on HTTP port `7180`. Monitoring sync checks the active Prometheus health path and recreates Prometheus when its running route prefix disagrees with the rendered configuration. It also compares Grafana's active Prometheus datasource URL with the rendered value and recreates Grafana when they differ. These checks repair interrupted runs that wrote configuration or provisioning files but stopped before the containers reloaded them. Monitoring verification queries Grafana's Prometheus datasource health endpoint and requires the Prometheus self-scrape target to be up, so route-prefix `404` failures cannot leave the dashboards or Targets page silently broken.

**`operator-credentials.json`** — machine-readable copy of the panel (`basic_auth_enabled`, `auth_username`, `downloads_path_prefix`, `sections[]` → `credentials[]` with `label`, `username`, `password`, `url`, `note`). Rendered to `/downloads/operator-credentials.json` from `deployment_portal_operator_credentials.json.j2`. It requires the same portal session as PEM downloads when enabled. Example:

```bash
curl -fsS -u "${DEPLOYMENT_PORTAL_BASIC_AUTH_USER:-portal}:${DEPLOYMENT_PORTAL_BASIC_AUTH_PASSWORD}" \
  "http://<ops-host>:81/downloads/operator-credentials.json" | jq .
```

**Lab default passwords (portal view):** In a fresh lab, CM is typically `admin` / `admin`, IPA admin `admin` / `PseTeam@123`, and pgAdmin, Grafana, and portal downloads auth often share **`postgres_password`** (`postgres`). EC2 SSH uses inventory user `ec2-user` with PEMs under `/downloads/ssh/` when `deployment_portal_expose_ssh_keys: true` (default). Full Ansible variable names and literals: [REFERENCE.md — Lab default passwords](REFERENCE.md#lab-default-passwords-override-before-production) — override there or below; do not paste production secrets into tickets.

**Overrides:** Set passwords and portal toggles in `group_vars/all.yml` or Jenkins job parameter **`ANSIBLE_GROUP_VARS_YAML`**, which accepts any valid Ansible variable mapping. Then run **`35_refresh_deployment_portal.yml`**.

**SSH key downloads:** `deployment_portal_expose_ssh_keys` — **`true`** (default) requests controller-key export; **`false`** disables it. The effective export is always forced off when `deployment_portal_basic_auth_enabled` is false, so PEMs are never placed in public downloads. With authentication enabled, two labeled PEMs appear when Terraform `sshkey.pem` and a distinct Auto-TLS key both exist. Host Inventory hides both header and per-row PEM links until `/api/session` succeeds; raw logged-out `/downloads/*` requests return `401`. Protected responses use `no-store`, download links include the portal generation revision, and logout revokes the token and asks the browser to clear site cache.

---

## Scenario B — Bare-metal deployment

The Ansible layer supports existing bare-metal RHEL or Ubuntu hosts without
Terraform or AWS. The controller must have direct private-network SSH access
to every node, or use an SSH bastion configured through
`ansible_ssh_common_args`.

### 1. Exclude cloud-only automation

Do not run these operations for bare metal:

- Terraform provisioning, Terraform inventory generation, or Terraform
  destroy.
- `36_install_ipaserver_ec2_startstop.yml`.
- `37_run_ipaserver_ec2_startstop.yml`.
- Jenkins `STARTSTOP_AUTOMATION`.

The current `pvc_setup.sh` identity path installs playbook **36**, including
from `DEPLOY_PHASE=all`. Until that helper is gated by deployment environment,
do not use `DEPLOY_PHASE=all` or `DEPLOY_PHASE=2` for bare metal. Run
`11_identity_setup.yml` directly as shown below. Run
`10_setup_deployment_portal.yml` directly too, because a portal-only wrapper
run can install playbook **36** when no identity phase is selected.

Portal, monitoring, ECS, and data services are optional. Base CDH does not
require them.

### 2. Create the inventory

Copy the Ansible-only template and replace every example address:

```bash
cd ansible-playbooks
cp inventory.example.ini inventory.ini
vi inventory.ini
```

For a controller on the same private network, set `ansible_host` and
`private_ip` to the node's private management address. Omit `public_ip` when
the node has none.

```ini
[ipaserver]
ipa-node ansible_host=10.54.75.10 private_ip=10.54.75.10 cldr_hostname=ipaserver

[cldr-mngr]
cm-node ansible_host=10.54.75.20 private_ip=10.54.75.20 cldr_hostname=cldr-mngr

[base-masters]
base-master ansible_host=10.54.75.30 private_ip=10.54.75.30 cldr_hostname=pvcbase-master

[base-workers]
worker1 ansible_host=10.54.75.31 private_ip=10.54.75.31 cldr_hostname=pvcbase-worker1
worker2 ansible_host=10.54.75.32 private_ip=10.54.75.32 cldr_hostname=pvcbase-worker2

# Keep both ECS groups defined even when ECS is not deployed.
[ecs-masters]

[ecs-workers]
```

For Active Directory, leave `[ipaserver]` empty or remove its host line.
For a dedicated PostgreSQL server, add a host to `[postgres]`; otherwise
playbook **23** installs PostgreSQL on `cldr-mngr`. Keep the established group
names from `inventory.example.ini`. Do not remove the empty `[ecs-masters]`
and `[ecs-workers]` headers: ECS-aware tasks reference those inventory groups
even when ECS deployment is disabled.

### 3. Configure bare-metal networking and identity

Put deployment-specific choices in `config.yml`:

```yaml
deployment_environment: baremetal
ansible_control_reachability: private
deployment_portal_access_profile: private
```

Set the SSH user in inventory, `config.yml`, or as an extra variable. It must
be `root` or have passwordless `become` access:

```yaml
ansible_user: root
```

For FreeIPA:

```yaml
identity_provider: freeipa
ipaserver_domain: cldr.internal.arpa
dns_forwarders: no-forwarders
```

For existing Active Directory:

```yaml
identity_provider: ad
ad_domain: corp.example.com
ad_kdc_host: 10.54.75.5
ad_dns_servers:
  - 10.54.75.5
ad_join_user: svc-cloudera-join
```

Keep `ad_join_password`, LDAP bind credentials, CM repository credentials,
and other secrets in Ansible Vault, environment variables, Jenkins
credentials, or a protected extra-vars file. Do not commit them.

### 4. Validate SSH and configuration

```bash
export ANSIBLE_PRIVATE_KEY=/path/to/private-key

ansible all -i inventory.ini -m ping -e @config.yml
ansible-playbook -i inventory.ini detect_identity.yml -e @config.yml
./run-playbook.sh 00_setup_ssh_preqs.yml --check
```

The detected identity provider must match the intended FreeIPA or AD mode.
If the controller genuinely has private routing but the fail-fast SSH probe
cannot detect it, pass
`-e ansible_ssh_reachability_skip=true`. Do not use that override to hide a
real routing failure.

Before deployment, ensure forward and reverse DNS, time synchronization,
required inter-node ports, supported OS repositories, and adequate disks are
available on the physical network.

### 5. Run the base-cluster phases

Run prerequisites with the wrapper, but invoke portal and identity directly
to exclude the EC2 helper:

```bash
# Mandatory OS and SSH prerequisites (00-09)
DEPLOY_PHASE=1 ./pvc_setup.sh

# Optional portal; skip when not required
ansible-playbook -i inventory.ini 10_setup_deployment_portal.yml -e @config.yml

# Mandatory identity and DNS; routes to FreeIPA or AD from configuration
ansible-playbook -i inventory.ini 11_identity_setup.yml -e @config.yml

# Mandatory PostgreSQL and Cloudera Manager (20-26)
DEPLOY_PHASE=3 ./pvc_setup.sh

# Mandatory for a Kerberos/LDAP-secured cluster (27-30)
DEPLOY_PHASE=cm_tls ./pvc_setup.sh

# Mandatory base CDH cluster (31)
DEPLOY_PHASE=cdh ./pvc_setup.sh

# Optional Prometheus, Grafana, exporters, Docker, and cAdvisor (32)
DEPLOY_PHASE=monitoring ./pvc_setup.sh
```

The wrappers load `config.yml`; when invoking `ansible-playbook` directly,
keep the explicit `-e @config.yml`. Do not run CM First Run manually in the
Cloudera Manager UI while playbook **31** is active.

ECS is optional and requires its own inventory groups, DNS wildcard,
Kubernetes, storage, and sizing prerequisites. Validate those requirements
before running `DEPLOY_PHASE=ecs`; excluding AWS playbooks alone does not make
an arbitrary bare-metal environment ECS-ready.

### 6. Verify the deployment

```bash
ansible-playbook -i inventory.ini 25_verify_cm.yml -e @config.yml
ansible-playbook -i inventory.ini 31_setup_base_cluster.yml \
  -e @config.yml --check

# Optional portal/monitoring verification
ansible-playbook -i inventory.ini 35_refresh_deployment_portal.yml \
  -e @config.yml
```

CM API calls should use the manager's private address. Bare-metal portal URLs
use private FQDNs or management IPs; no public-IP or AWS security-group
behavior is required.

---

## Scenario C — macOS control node (wrapper scripts)

```bash
# From a directory containing .tfvars.env or .tfvars.yaml and license.txt
./clone_and_run_pvc_automation.sh
```

Requirements on macOS:
- **bash** (scripts use `#!/usr/bin/env bash`)
- **Homebrew** for auto-install of Terraform, AWS CLI, `jq`
- `.tfvars.env` or `.tfvars.yaml` in the current directory (or set `TFVARS_FILE`)

YAML example (`.tfvars.yaml`):

```yaml
aws_region: ap-southeast-1
environment: development
cm_version: "7.13.5.0"
instance_groups:
  cldr_mngr:
    count: 1
    instance_type: m6a.4xlarge
    volume_size: 300
```

See repo root `.tfvars.yaml` for the full template.

---

## E2E validation checklist (greenfield Jenkins)

Use this after **DESTROY_STACK** (or a new `ENVIRONMENT` workspace) for a full regression of Kerberos, CMS, and agent heartbeat.

### EC2 start / stop / describe (ipaserver)

| Step | Jenkins / CLI |
|---|---|
| 0 | **Terraform (TERRAFORM stage):** `ipaserver_ec2_startstop_iam_enabled=true` (default) attaches an IAM instance profile to **ipa_server** EC2 with `ec2:DescribeInstances`, `ec2:DescribeInstanceStatus` (unscoped), and `ec2:StartInstances` / `ec2:StopInstances` scoped to **`tag:environment`** = `pvc_cluster_tags.environment` (Jenkins **`ENVIRONMENT`** / `deployment_name_prefix`, e.g. `ptgtyv1` — not the Jenkins UI default `development` unless that is your workspace) and **`tag:Group`** ∈ Terraform `instance_groups` keys. **Re-run terraform apply** after changing IAM, `instance_groups`, or `environment` so the profile attaches to ipaserver. |
| 1 | Playbook **`36_install_ipaserver_ec2_startstop.yml`** runs after standalone **PORTAL**, or at the start of **IDENTITY** when that phase is also selected; a combined pipeline defers PORTAL's copy so the package/template install runs once and still precedes FreeIPA/AD work. **`STARTSTOP_AUTOMATION`** re-runs deploy via playbook **37** when **`EC2_STARTSTOP_DEPLOY_SCRIPT=true`**. On ipaserver: **`ls -la /root/*_cldr_ec2_strt_stp.sh`** (prefix = sanitized Jenkins **`ENVIRONMENT`** / **`deployment_name_prefix`**, e.g. `ptgtyv1_cldr_ec2_strt_stp.sh`). |
| 2 | Jenkins: check **`STARTSTOP_AUTOMATION`** (in **`PIPELINE_STAGES`** — use **`REFRESH_JENKINSFILE=YES`** if the checkbox is stale). Set **`EC2_STARTSTOP_DEPLOY_SCRIPT`** / **`EC2_STARTSTOP_RUN_SCRIPT`**, **`EC2_STARTSTOP_OPERATION`** (`describe` \| `start` \| `stop`), **`EC2_STARTSTOP_GROUPS`** (comma-separated Terraform `instance_groups` keys → EC2 tag **`Group`**; **never `ipa_server` for start/stop**), and **`ENVIRONMENT`** (→ tag **`environment`**; must match your workspace, e.g. `ptgtyv1`). |
| 3 | **`stop` from Jenkins:** set **`EC2_STARTSTOP_CONFIRM=true`**. Manual stop on ipaserver: `<script> stop <prefix> <hostgroup> …` prompts **`yes`** (`<prefix>` = EC2 **`tag:environment`** / Jenkins **`ENVIRONMENT`**; script basename from **`deployment_name_prefix`**). Manual runs use **ipaserver IMDS** credentials, not the Jenkins agent AWS profile. |
| 4 | Example on ipaserver: `ptgtyv1_cldr_ec2_strt_stp.sh describe ptgtyv1 pvcbase_worker pvcecs_worker` (prefix = Jenkins **`ENVIRONMENT`** / EC2 **`tag:environment`**; also `/root/<basename>`) |

### Tear down (fresh stack)

| Step | Jenkins / CLI |
|---|---|
| 1 | `PIPELINE_STAGES` includes **`DESTROY_STACK`** (alone or last in the same build after other stages). |
| 2 | Set **`DESTROY_STACK_CONFIRM=true`** (required unless `DRY_RUN=true` for destroy plan only). |
| 3 | Optional: **`CLEANUP_BEFORE_DESTROY=true`** runs `99_cleanup.yml` with `cleanup_e2e=true` before `terraform destroy`. |
| 4 | Match **`OWNER`** and **`ENVIRONMENT`** to the workspace you intend to wipe (same tfvars as deploy). |
| 5 | CLI equivalent: `DESTROY_STACK_CONFIRM=true ./clone_and_run_terraform_destroy.sh` (see repo root / `jenkins/scripts/run-destroy-stack.sh`). |

### Full deploy stage order (fixed)

`VALIDATE` → `TERRAFORM` → `PREREQS` → `PORTAL` (when `DEPLOYMENT_PORTAL_ENABLED`) → `MONITORING` (immediately after PORTAL when enabled) → `IDENTITY` → `CM_INSTALL` → **`CM_TLS_KRB_LDAP`** → `CDH_INSTALL` → `ECS_INSTALL` (optional).

**`CM_TLS_KRB_LDAP`** runs `pvc_setup.sh` phase **`cm_tls`** in Labs order: **`27` → `29` → `30` → `28`** (Auto-TLS, CMS, LDAP, Kerberos).

Before creating or recovering the ECS cluster, `ECS_INSTALL` polls CM host
health for the ECS master and every worker. Parcel distribution starts only
after all expected hosts are registered and none reports `BAD` health. The
default gate waits up to six minutes
(`ecs_cm_host_health_wait_retries: 24`,
`ecs_cm_host_health_wait_delay: 15`) and reports each bad host's CM health
checks. After cleanup or reboot, verify `cloudera-scm-agent`, agent TLS logs,
clock synchronization, and disk health rather than repeatedly retrying parcel
activation against a bad host.

Set **`ANSIBLE_GROUP_VARS_YAML`** (or `group_vars/all.yml`) so **`ipaadmin_password`** / **`common_password`** match the FreeIPA install; Jenkins maps **`OWNER`** → `deployment_owner` and **`ENVIRONMENT`** → `deployment_name_prefix`.

### Post-deploy verification

| Area | What to check |
|---|---|
| **Kerberos / KDC** | Playbook **28** ends with `verify_cm_kerberos_enabled.yml` (`GET /cm/kerberosInfo` → **`kerberized=true`**, realm matches `cluster_realm`). CM API Kerberos REST uses **HTTPS :7183** when Auto-TLS is on. On ipaserver: `ipactl status` → **`krb5kdc` RUNNING**. |
| **CMS monitors** | CM → **Cloudera Management Service**: **Service Monitor**, **Host Monitor**, **Event Server** **RUNNING**; firehose port listening (playbook **28**). Service Monitor heap defaults to 6 GiB; Host load/disk/memory columns populate when Host Monitor is healthy. |
| **Agent heartbeat** | CM → **Hosts**: **Last Heartbeat** fresh (~minutes) on all commissioned hosts. If stale: re-run **27** (agent reconcile) or **`reconcile_cm_agents.yml`**; confirm SG **7182/7183** agent→manager and `use_tls` after **27**. |
| **ZooKeeper** | Base cluster → **ZooKeeper** → at least one **Server** role on `base-workers` (playbook **31** fails if zero servers). Required before Stop Cluster / Deploy Client Config after KDC. |
| **Portal / URLs** | `jenkins/artifacts/access-urls.txt` and deployment portal index (when enabled). |

Re-run **`CM_TLS_KRB_LDAP`** only after **`CM_INSTALL`** (and **`IDENTITY`** for FreeIPA) if a mid-pipeline fix is needed; for KDC-only issues re-run **`30_setup_cm_krbs.yml`** from `ansible-playbooks/`.

### When to restart `cloudera-scm-server` / `cloudera-scm-agent` (automation gates)

Cloudera requires a **CM Server restart** after mutating `/cm/config` (Kerberos, LDAP, Auto-TLS `generateCmca`, JDBC-related server files). **Agents** must restart after **Auto-TLS** (new agent certs / `use_tls`) or when **`config.ini`** (`server_host`, `reported_hostname`, `use_tls`) changes; they do **not** need restart for idempotent package install, **`ensure_cm_postgres_databases`** (play **28** DB ensure only), or CMS API start when roles are already healthy.

| Trigger | `cloudera-scm-server` | `cloudera-scm-agent` | Playbook / task |
|--------|------------------------|----------------------|-----------------|
| Auto-TLS `generateCmca` applied | **Required** | **Required** (cluster-wide; reconcile + one-shot gate in **27**) | `apply_cm_restart_after_config.yml`, `reconcile_cm_agents.yml`, `mandatory_restart_cm_agent_after_autotls.yml` (mandatory wave only when `cm_agent_reconcile_after_autotls: false`) |
| Auto-TLS already complete (API + truststore present) | Skip | Skip | **27** `cm_autotls_noop_this_run` |
| Kerberos `/cm/config` PUT or `importAdminCredentials` | **Required**; config-only drift with confirmed stored credentials performs one restart, not a redundant re-import/restart | Optional (manager agent skipped when `cm_scm_server_restart_manager_agent: auto`) | **30** `apply_cm_restart_after_config.yml` when `cm_restart_after_config_change` |
| LDAP settings changed | **Required** | Skip by default (`auto`) | **29** `apply_cm_restart_after_ldap.yml` → canonical guarded restart helper |
| PostgreSQL server restart while CM was up | **Required** (refresh JDBC pools) | No | `restart_postgresql.yml` |
| CM package install / `db.properties` already present | Start if inactive only | `restart_cm_agent_if_needed.yml` (config or inactive) | **24** |
| CMS MGMT truststore PUT after Auto-TLS | No (CMS service restart via API) | No | **27** `reconcile_cm_cms_after_autotls.yml` only when truststore PUT **changed** |
| CMS play **28** (psql ensure, REST configure) | **No** | No | `configure_cm_cms_api.yml` restarts CMS only when monitors unhealthy or config drift |

Override: **`cm_scm_server_restart_manager_agent`**: `auto` (default), `always`, or `never` on manager agent restart after scm-server restart in `apply_cm_restart_after_config.yml`.

### CM agent heartbeat recovery (after Auto-TLS / stale heartbeats)

When **all** CM hosts show stale **Last Heartbeat** after playbook **27** or a failed CM restart, bring **CM Server** up first, then restart agents.

**On `cldr-mngr` (SSH):**

```bash
sudo systemctl restart cloudera-scm-server
# Wait until HTTPS API responds (Auto-TLS default port 7183):
curl -sk -u admin:'<cm_admin_pass>' 'https://<cldr-mngr-fqdn>:7183/api/version'
curl -sk -u admin:'<cm_admin_pass>' 'https://<cldr-mngr-fqdn>:7183/api/v59/cm/version'
```

**Cluster-wide agents (Ansible ad-hoc or playbook):**

```bash
cd ansible-playbooks
export ANSIBLE_PRIVATE_KEY=/path/to/sshkey.pem
ansible -i inventory.ini 'all:!ipaserver' -b -m systemd \
  -a 'name=cloudera-scm-agent state=restarted enabled=yes'
```

Or re-run **`reconcile_cm_agents.yml`** / **`27_setup_cm_autotls.yml`** once `/cm/version` is healthy. Playbook **27** restarts CM Server before mass agent reconcile and **fails** if the API is still down (avoids restarting every agent while CM is offline).

Jenkins: set **`cm_autotls_force_run: true`** in **`ANSIBLE_GROUP_VARS_YAML`** and re-run **`CM_TLS_KRB_LDAP`** when you need generateCmca despite CM already reporting Auto-TLS (see `jenkins/README.md`).

### Alignment with cloudera-labs `cm_autotls` / `cm_kerberos` reference pattern

A user-supplied "working" reference playbook pattern (Caddy `proxy_host` CM API, `cloudera.cluster.cm_autotls` / `cm_kerberos` **modules** with `trusted_ca_certs`/`state: present`, restart-then-Caddy-flip order) was compared against `27_setup_cm_autotls.yml` / `30_setup_cm_krbs.yml`. Findings:

| Reference pattern | This repo | Verdict |
|---|---|---|
| `cloudera.cluster.cm_autotls` / `cm_kerberos` **modules** (`state: present`, `trusted_ca_certs`, `kdc_host`) | **These modules do not exist** in the pinned collection (`git+cloudera.cluster.git,v4.4.0` — checked `plugins/modules/*.py`). Only `roles/cloudera_manager/autotls` and `roles/cloudera_manager/kerberos` exist, calling the `cloudera.cluster.cm_api` **action plugin** (`generateCmca` / `importAdminCredentials` — the same CM REST endpoints this repo already calls via `ansible.builtin.uri`), plus a separate `cloudera_manager.config` role dependency. | **Not adopted.** The pasted reference names modules this collection version does not ship; the closest real equivalent (the roles) needs the full Labs `module_defaults`/inventory-group convention the task asked to avoid. Our REST-based flow already implements the same underlying CM API calls the roles wrap. |
| CM API via Caddy `proxy_host` :80 (HTTP→CM :7180, then :7183 after Auto-TLS) | CM/ECS are **not** on Caddy by design (`caddy_vhost_urls.j2` serves portal/pgAdmin/monitoring/IPA only) — direct `https://<cldr-mngr>:7183` / `:7180`. See `.cursor/LEARNINGS.md` and "CM UI hostname" note above. | **Architectural gap, left as-is.** Fronting CM through Caddy would need `cm_config_api_via_caddy_proxy`-style wiring end-to-end (frontend_url, module_defaults host/port) beyond this fix's scope. Flagged for the user — see below. |
| CA bundle on CM host (FreeIPA CA + optional Caddy self-signed) trusted **before** Auto-TLS via `trustedCaCerts` | `auto-tls*.json.j2` already emits `trustedCaCerts` from `use_freeipa_for_crt_mgmt`, but the default was hardcoded `false` regardless of identity provider — FreeIPA deployments silently got **no** IPA CA trust in the Auto-TLS truststore. | **Fixed.** `use_freeipa_for_crt_mgmt` now defaults to `identity_provider_effective == 'freeipa'` and remains overridable through group vars or Jenkins `ANSIBLE_GROUP_VARS_YAML`. New `common_tasks/resolve_cm_autotls_trusted_ca.yml` `stat`s `/etc/ipa/ca.crt` on the CM host first and disables the flag (with a warning) instead of sending generateCmca a path that does not exist. Caddy's self-signed cert is **not** added — Caddy does not front CM here, so there is no matching cert to trust. |
| `auto_tls_changed` → restart agents → restart scm-server (wait `:7183`) → flip Caddy frontend → restart CMS | `27_setup_cm_autotls.yml`: restart scm-server → wait `/cm/version` healthy → restart the CM host's own agent → cluster-wide agent reconcile (`hosts: all:!ipaserver`) → ensure agent truststore (`cm-auto-global_truststore.jks`) → reconcile CMS trust + restart CMS. No Caddy flip (no CM Caddy frontend to flip). | **Kept as-is.** This ordering (server → local agent → cluster agents → truststore → CMS) was hardened across many prior fixes (`fix-cms-truststore-stat`, `fix-autotls-truststore-on-cm`, `cms-trust-respect-autotls-intent`, etc.) for CM's actual truststore-materialization behavior; it is not a straight port of the generic Labs role's handler order and changing it risks reintroducing already-fixed bugs. |
| `cloudera.cluster.cm_kerberos` (`kdc_host`, `kdc_admin_host`, `realm`, IPA `state: present`) | `30_setup_cm_krbs.yml` PUTs `/cm/config` (`KDC_HOST`, `KDC_ADMIN_HOST`, `SECURITY_REALM`, `KDC_TYPE`, `KRB_ENC_TYPES`) only when those values differ, then POSTs `/cm/commands/importAdminCredentials` over **HTTPS `:7183`** when credential evidence is missing. The normal pre-cluster `kerberosInfo.kerberized=false` state is not configuration drift and no longer forces a redundant PUT or pre-import CM restart. AD-specific `/cm/kerberosConfig` values are read and reconciled independently. | **Aligned and idempotent.** Actual non-secret drift is printed with current and desired values. If credentials are not current, import still runs even when `/cm/config` already matches. If `kerberized` remains `false` after import, check KDC port 88 from CM, the KDC admin password, and `cloudera-scm-server.log`; see the **`kerberized=false`** troubleshooting row below. |

**Action needed from the user (not implemented here):** `cm_config_api_via_caddy_proxy` and `cm_apply_caddy_frontend_url` already exist in `group_vars/all.yml` but are marked **Deprecated** (`docs/REFERENCE.md`) — CM-behind-Caddy was tried previously and this repo settled on direct `:7180`/`:7183` access instead (see `.cursor/LEARNINGS.md` "CM UI hostname ... is Caddy-only" note). If you still want the reference's Caddy `proxy_host` :80 pattern for CM, that is a deliberate un-deprecation + Caddy vhost/`frontend_url` wiring change, not a bug fix — flag it explicitly and we can scope that separately rather than silently re-enabling a path this codebase already moved away from.

---

## Cleanup runbook

Always requires explicit confirmation:

```bash
ansible-playbook -i inventory.ini 99_cleanup.yml \
  -e cleanup_enabled=true -e cleanup_confirm=true \
  -e <scope_toggle>=true
```

### Common cleanup scopes

```bash
# Stop CMS only
ansible-playbook -i inventory.ini 99_cleanup.yml \
  -e cleanup_enabled=true -e cleanup_confirm=true \
  -e cleanup_stop_cms=true

# Delete base cluster
ansible-playbook -i inventory.ini 99_cleanup.yml \
  -e cleanup_enabled=true -e cleanup_confirm=true \
  -e cleanup_delete_base_cluster=true

# Remove CM, keep PostgreSQL data
ansible-playbook -i inventory.ini 99_cleanup.yml \
  -e cleanup_enabled=true -e cleanup_confirm=true \
  -e cleanup_remove_cm=true -e cleanup_remove_cm_agents=true \
  -e cleanup_stop_postgres=true

# Full end-to-end teardown
ansible-playbook -i inventory.ini 99_cleanup.yml \
  -e cleanup_enabled=true -e cleanup_confirm=true \
  -e cleanup_e2e=true
```

See [REFERENCE.md](REFERENCE.md#cleanup-99_cleanupyml) for all toggles.

### Service-data reset while preserving installation assets

Use `98_cleanup_cluster_services.yml` when rebuilding only the base and/or ECS
clusters. Unlike `99_cleanup.yml`, this workflow preserves CM, agents, packages,
agent host UUIDs, `/opt/cloudera/parcels`, `/opt/cloudera/csd`, parcel caches,
and package repositories.

Preview first:

```bash
cd ansible-playbooks
./cleanup-cluster-services.sh --scope all
```

Execute for `base`, `ecs`, or `all`:

```bash
./cleanup-cluster-services.sh --scope all --execute
```

Direct Ansible execution requires the exact confirmation token:

```bash
ansible-playbook -i inventory.ini 98_cleanup_cluster_services.yml \
  -e cleanup_cluster_services_scope_input=all \
  -e cleanup_cluster_services_execute_input=true \
  -e cleanup_cluster_services_confirm_input=DELETE-CLUSTER-SERVICE-DATA
```

Base-cluster reset submits the cluster stop command, polls its CM command ID to
successful completion, deletes the registration, and requires an explicit
follow-up HTTP 404. Targeted ECS reset is recovery-oriented because an
incomplete First Run may leave CM services marked running even though required
Kubernetes workloads do not exist. It aborts active ECS commands, deletes the
incomplete CM services directly (non-Docker services first and Docker last),
verifies that the service list is empty, and then deletes the ECS registration.
Normal full cleanup (`99_cleanup.yml`) retains stop-before-delete behavior. The
playbook then stops the preserved agent, removes explicitly allowlisted service
configuration, data, logs, runtime state, and discovered service-specific
`/tmp` traces, recreates the agent process directory, and restarts the agent.

Base-node cleanup includes the traditional reinstall-conflict locations
`/hadoop-ozone`, the OM/SCM/Recon metadata leaves below
`/var/lib/hadoop-ozone`, `/impala`, `/hdfs`, `/dfs`, `/hadoop*`, `/yarn*`,
`/var/local/kafka`, `/tmp/.scm_prepare_node.lock`, `/tmp/kafka-logs`, and
generated `/etc` trees for all supported Cloudera services. Wildcard-equivalent
targets are discovered and printed during preview, then removed individually
through `ansible.builtin.file`.

For ECS, this is a destructive rebuild rather than a lightweight runtime reset:
it runs the parcel-shipped `rke2-killall.sh` twice, runs
`rke2-uninstall.sh`, refuses to delete configured ECS storage while it is
mounted, and removes only `ecs_docker_data_path`, `ecs_lso_data_path`, and
`ecs_longhorn_data_path` plus allowlisted RKE2/ECS state, including managed
Docker and containerd library roots. Standalone etcd/k3s library roots outside
the RKE2/Rancher tree are not removed. Parcel and CSD content remain.
PostgreSQL is not modified by base/ECS cleanup. The preserved agent UUID retains
the host identity; it does not recreate deleted clusters or roles.

### Manual incomplete ECS registration recovery from IPAServer

Use this only after an ECS First Run failed and CM's stop command repeatedly
references Kubernetes workloads that were never created, such as
`yunikorn-admission-controller not found`. Prefer the automated
`ECS_CLEANUP` stage; this manual sequence mirrors its CM API recovery when an
operator needs to interrupt a stuck command immediately.

1. Stop the Jenkins build so it does not submit competing CM operations.
2. In CM, open **Running Commands** and abort the stuck ECS stop/delete command,
   or abort it through the API below.
3. Run the commands on IPAServer using the manager's private FQDN or private IP.
   Do not use the manager public EIP from inside the VPC.

Set the endpoint and cluster name, then enter the real CM administrator password
interactively. The password is JSON-encoded so characters such as `#`, `:`,
quotes, or backslashes cannot corrupt the temporary Ansible variables file:

```bash
export CM='https://cldr-mngr.cldr.internal.arpa:7183/api/v58'
export CLUSTER='e2etestkona-ecs-cluster'

read -rsp 'CM admin password: ' CM_PASS; echo
CM_PASS="$CM_PASS" python3 -c \
  'import json, os; print(json.dumps({"cm_user": "admin", "cm_pass": os.environ["CM_PASS"]}))' \
  >/tmp/cm-auth.json
chmod 600 /tmp/cm-auth.json
unset CM_PASS
```

List active cluster commands:

```bash
ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/clusters/{{ lookup("env","CLUSTER") }}/commands method=GET user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true'
```

For each result whose `active` value is `true`, set its command ID and abort it:

```bash
export CMD_ID=12345

ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/commands/{{ lookup("env","CMD_ID") }}/abort method=POST user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true status_code=200,400,404'
```

List the cluster's CM services:

```bash
ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/clusters/{{ lookup("env","CLUSTER") }}/services method=GET user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true'
```

For a complete cluster, stop each returned service and poll the returned command
ID before deletion:

```bash
export SERVICE=ecs

ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/clusters/{{ lookup("env","CLUSTER") }}/services/{{ lookup("env","SERVICE") }}/commands/stop method=POST user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true status_code=200'
```

Set `CMD_ID` to the returned command ID and repeat this query until `active` is
`false`:

```bash
export CMD_ID=12345

ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/commands/{{ lookup("env","CMD_ID") }} method=GET user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true status_code=200,404'
```

If the ECS service stop repeats a missing-workload error, abort that command.
The CM service DELETE endpoint—and the pinned `cloudera.cluster.service`
module's `state=absent` path—does not require a prior service stop. Delete all
non-Docker services first and the Docker service last, using the exact service
names returned by the list request:

```bash
export SERVICE=ecs

ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/clusters/{{ lookup("env","CLUSTER") }}/services/{{ lookup("env","SERVICE") }} method=DELETE user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true status_code=200,404'
```

After the service-list request returns an empty `items` array, delete the empty
cluster registration:

```bash
ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/clusters/{{ lookup("env","CLUSTER") }} method=DELETE user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true status_code=200,404'

rm -f /tmp/cm-auth.json
unset CM CLUSTER CMD_ID SERVICE
```

Do not delete Kubernetes resources manually before removing the CM service and
cluster registrations. After the registration is absent, run the automated ECS
cleanup to execute the parcel-provided RKE2 kill/uninstall helpers and remove
the allowlisted node state before reinstalling ECS.

Base, ECS, and E2E cleanup preserve service-owned `/var/lib` directories by
default. Set `cleanup_remove_service_lib_dirs=true` for playbook 99, or pass
`--remove-service-lib-dirs` to `cleanup-cluster-services.sh`, to remove the
corresponding allowlisted service libraries. PostgreSQL, FreeIPA, and Cloudera
Manager server state remain controlled by their separate cleanup switches.
When `99_cleanup.yml` removes CM (`cleanup_remove_cm=true` or
`cleanup_e2e=true`), CM-only cleanup resets `scm` and `rman`; E2E cleanup,
after successfully stopping/deleting base and ECS clusters, resets every
configured PostgreSQL service database. CM/CMS are stopped and remaining
database sessions are terminated before schemas are reset. Database containers
and login roles are preserved;
tables, sequences, functions, views, extensions, and other schema objects are
removed. ECS cleanup refuses to proceed while configured storage or managed
container-runtime `/var/lib` paths are mounted. The E2E path removes CM
server/agent packages, supervisor state, CSDs, parcels, parcel repositories, and
cluster-node service state. Even with `cleanup_e2e=true`, PostgreSQL data and
packages are preserved unless the separate `cleanup_remove_postgres_*` toggles
are explicitly enabled.

### Clean Base First Run retest while preserving parcel files

Use the rebuild workflow for an empty test cluster so playbook **31** executes
the supplied working reference sequence from a fresh CM cluster shell:

```bash
cd ansible-playbooks
./rebuild-base-cluster.sh --inventory inventory.ini --execute
```

The workflow deletes only the Base cluster registration from CM, removes Base
service data, resets the Hive, Hue, Ranger, and Knox schemas, and recreates the
cluster through playbook **31** using the supplied reference order: cluster
shell, Core Settings, hosts, parcel activation, dependency-ordered services,
host templates and role assignment, Auto-TLS, then First Run. It preserves CM,
CMS, FreeIPA, ECS,
`/opt/cloudera/parcels`, `/opt/cloudera/csd`, the CM parcel cache, repositories,
and agent host UUIDs. Recreating the CM cluster is required so the preserved
parcel is associated and activated against the recreated cluster and its hosts;
the parcel archive does not need to be downloaded again.

Do **not** clean all Base service data while retaining the old CM Base cluster
registration. That leaves CM's cluster-level parcel stage at `ACTIVATED` while
restarted agents can report no detected CDH release. First Run then waits seven
minutes and fails before service initialization with `Host(s) missing this
release`.

If node data and service schemas were already cleaned through that unsupported
shortcut and First Run failed at release detection before formatting HDFS,
delete only the stale Base cluster registration in CM and rerun playbook **31**.
Do not clean the nodes or databases again. For example, on the CM host:

```bash
read -rsp 'CM admin password: ' CM_PASS; echo
curl -kfsS -u "admin:${CM_PASS}" -X DELETE \
  'https://127.0.0.1:7183/api/v58/clusters/cmtestv2-base-cluster'
unset CM_PASS
```

Replace the cluster name or API version when they differ. The equivalent CM UI
operation is **Clusters → Delete** for the stopped Base cluster; do not delete
hosts or parcels. Playbook **31** then recreates the service/role topology and
reactivates the already-cached parcel before one clean First Run.

### Manual PostgreSQL reset of the CM `scm` schema

Service-only reset (`98_cleanup_cluster_services.yml`) **does not** change the
CM PostgreSQL database. Use the steps below when you need an empty `scm` schema
so Cloudera Manager can be re-initialized (for example after a failed first
install or before re-running `scm_prepare_database.sh` / playbook **24**) while
keeping CM packages, agents, parcels, and CSDs on the nodes.

**When to use this (partial / CM DB only) vs full cleanup (`99_cleanup.yml`):**

| Goal | Approach |
|---|---|
| Rebuild base/ECS clusters only; keep CM DB and CM state | `98_cleanup_cluster_services.yml` (no PostgreSQL changes) |
| Wipe CM (and Reports Manager) DB schemas; optionally uninstall CM | `99_cleanup.yml` with `cleanup_remove_cm=true` or `cleanup_e2e=true` and `cleanup_reset_service_databases=true` (default) — see [REFERENCE.md](REFERENCE.md#cleanup-99_cleanupyml) |
| Wipe only the `scm` schema inside the existing `scm` database; CM still installed | Manual SQL below (or CM-only **99** scope above) |

**Warnings:**

- **Destructive** — removes all tables and other objects in the `scm` schema.
  CM configuration, cluster metadata, and wizard state in that schema are lost.
- **Stop Cloudera Manager** — stop `cloudera-scm-server` and CMS
  (`cloudera-scm-headlamp` / Reports Manager) before running SQL so no sessions
  hold locks on `scm` objects.
- **Backup** — dump the database or schema if you might need to recover
  (`pg_dump -Fc -n scm …` or a snapshot of the PostgreSQL data directory).
- **Permissions** — connect as a role that can drop objects in the `scm` schema
  (typically the `scm` database owner or PostgreSQL superuser). Defaults:
  database `scm`, owner `scm` (`group_vars/all.yml`).

Connect to the CM database on the PostgreSQL host (see portal **Database &
pgAdmin** or `postgres_host_fqdn` / `postgres_port` in inventory), then run
**one** of:

**Option 1 — drop each table in the `scm` schema:**

```sql
DO $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN (SELECT tablename FROM pg_tables WHERE schemaname = 'scm') LOOP
        EXECUTE 'DROP TABLE IF EXISTS ' || quote_ident(r.tablename) || ' CASCADE';
    END LOOP;
END $$;
```

**Option 2 — drop and recreate the schema (simpler):**

```sql
DROP SCHEMA scm CASCADE;
CREATE SCHEMA scm;
```

After reset, grant ownership on the new schema to the CM DB user if you used
Option 2 (`GRANT ALL ON SCHEMA scm TO scm;` / `ALTER SCHEMA scm OWNER TO scm;`
when your install expects the `scm` role to own the schema). Restart
`cloudera-scm-server`, then re-run CM database preparation and the CM playbooks
(**23**–**24**) as needed.

---

## Troubleshooting

### PGDG metadata failure during prerequisite reruns

PostgreSQL's PGDG repository is needed only on the resolved PostgreSQL database
host. Generic RHEL prerequisite, Python, and Java package transactions disable
`pgdg*`, so an unavailable PGDG mirror does not block adding or reconciling
unrelated cluster nodes. PGDG repository definitions remain disabled by default
on every RHEL host, including the PostgreSQL host. This quarantine runs before
playbook 01's package-manager installation and full update, and identity-client
installation also excludes `pgdg*`. PostgreSQL client/server package
transactions explicitly enable PGDG only for that transaction. Playbook 08
installs the PostgreSQL client only on the database host, and playbooks 08/23
skip repository refresh when the required PostgreSQL binaries are already
installed.

Fresh PostgreSQL package transactions enable only the versioned repository
`pgdg<postgresql_version>` (default `pgdg17`). They do not enable the broad
`pgdg*` pattern, because that also enables `pgdg-common`; an unavailable
`pgdg-common` metadata endpoint must not block packages supplied entirely by
the versioned PostgreSQL repository. Before installing, automation refreshes
only that exact repository and verifies every requested package is listed.
Metadata and package operations retry with bounded delays, then installation
must produce an executable versioned `psql` or `postgres` binary. This provides
the same fail-fast contract in playbooks 08 and 23 and the CM database fallback.

The PGDG repository RPM is normalized after installation. Recent repository RPM
versions generate a `rhel-$releasever_major.$releasever_minor-$basearch` URL,
while the complete repository is published at the stable major-version path
(`rhel-8-$basearch` or `rhel-9-$basearch`). Automation writes that tested path
for the exact versioned repository, keeps package GPG verification enabled, and
disables only `repomd.xml` signature verification because current upstream
metadata signatures fail against the key bundled by the repository RPM.

Playbook **08** detects PostgreSQL clients by their configured versioned binary
path (for example `/usr/pgsql/17/bin/psql`), `/usr/bin/psql`, and supported
alternate versioned paths. It does not rely on the remote login `PATH`.
Therefore an existing client skips both PGDG repository installation and the
PGDG package transaction, even when `psql --version` would fail from the shell.

PostgreSQL and Cloudera Manager are not restarted on a healthy playbook 23
rerun merely because the CA certificate is copied to newly added hosts.
PostgreSQL restarts only after a new installation/cluster initialization,
PostgreSQL configuration change, server TLS material creation, or an explicit
`postgres_force_restart: true`. Cloudera Manager restarts only when PostgreSQL
was actually restarted and CM was active beforehand.

**Parallel parcel processing:** The deployment remains pinned to
`cloudera.cluster` v4.4.0; upstream PR
[`cloudera-labs/cloudera.cluster#355`](https://github.com/cloudera-labs/cloudera.cluster/pull/355)
is unmerged and its public parameter/return contract is still under review.
The local `activate_cluster_parcels.yml` helper provides the useful behavior
without consuming that unstable API: a list of `{name, parcel_version}` targets,
bounded parallel processing, one timeout per parcel, transient HTTP 400 command
retries, aggregate failures, and backward-compatible single-parcel calls.
Base CDH and CFM parcels run concurrently when CFM is enabled; ECS uses the same
helper with one item. Tune `cluster_parcel_max_workers`,
`cluster_parcel_timeout_seconds`, and the command retry variables in
`group_vars/all.yml`. The default parcel workflow deadline is four hours because
large public archive downloads can exceed one hour. A rerun resumes the parcel's
current CM stage instead of restarting an existing download.

**FreeIPA `ipa-server-install` `FileNotFoundError` [Errno 2] — diagnostic bundle (run on ipaserver as root, paste output):**

```bash
{
  echo "=== $(date -Is) $(hostname -f) ==="
  ipactl status || true
  hostname -f; hostname -s; getent hosts "$(hostname -f)" || true
  command -v host dig ipa-server-install || true
  rpm -qa 'ipa*' '389-ds*' bind-utils openldap 2>/dev/null | sort
  ls -la /etc/ipa /var/lib/ipa /var/lib/ipa/sysrestore /var/lib/ipa/sysupgrade 2>/dev/null || true
  ls -la /etc/dirsrv/ /etc/openldap/ldap.conf 2>/dev/null || true
  grep -nE 'FileNotFoundError|ipachangeconf|newConf|install_check' /var/log/ipaserver-install.log 2>/dev/null | tail -25
  tail -n 60 /var/log/ipaserver-install.log 2>/dev/null || true
} | tee /tmp/ipa-install-debug.txt
```

| Issue | Action |
|---|---|
| **RHEL package install fails after DNS update** (`Could not resolve host: rhui.<region>.aws.ce.redhat.com`) | The client resolver points to FreeIPA first, but IPA forwarding to the AWS VPC resolver is not healthy. Current automation installs identity-client packages before DNS cutover, reconciles `ipa dnsconfig-mod --forwarder=<vpc-dns> --forward-policy=first`, and waits for the regional RHUI name to resolve before enrollment. It reapplies and verifies managed DNS after both server and client installers, because IPA/realm tools may modify resolver settings. On RHEL 8/9/10, `/etc/NetworkManager/conf.d/90-cldr-managed-dns.conf` makes NetworkManager leave `/etc/resolv.conf` under Ansible control; `/etc/sysconfig/network` is intentionally unused because it is not authoritative. Re-run the full **IDENTITY** stage so playbook **12** repairs the IPA forwarder before **13/16**. On ipaserver verify `ipa dnsconfig-show --all --raw` and `dig +short @127.0.0.1 rhui.<region>.aws.ce.redhat.com A`. |
| Wrong identity detected | Run `detect_identity.yml`; set `identity_provider: freeipa` or `ad` to override |
| **Cloudera repository download fails on only some hosts with `[Errno 101] Network is unreachable`** while peers download the same `archive.cloudera.com` URL | The archive hostname publishes IPv4 and IPv6; hosts without an IPv6 default route can fail when Python selects the AAAA record. Public CM repository setup downloads the repo file with `curl` forced to IPv4 and writes `ip_resolve=4` into the `cloudera-manager` yum section so later DNF package downloads also use IPv4. Credentials are supplied to curl over stdin rather than its process arguments. If the IPv4 download fails, verify the host has an IPv4 default route/NAT path. |
| **Fresh ECS install fails creating environment `cldr`** with `NameResolutionError` for `console-cdp.apps.<domain>`; CM then reports `JSONDecodeError` reading `describeEnvironment.txt` | The JSON error is secondary: the vendor CLI wrote its DNS failure instead of JSON. The CLI Job may run on any ECS worker, so checking only the master is insufficient. The identity router creates the FreeIPA `*.apps` record immediately after the other DNS records (**14 → 19**) and before client enrollment; playbook **33** also imports **19** as a standalone/rerun safety net. Before CM embedded-control-plane First Run is submitted, automation now requires the console hostname to resolve to the ECS master private IP from **every ECS master and worker**, using each node's normal resolver. The direct FreeIPA query still uses a bounded two-second `dig`, and normal resolver propagation waits up to `ecs_console_dns_wait_retries × ecs_console_dns_wait_delay` per node (default 120 seconds). If an installation already hit the race, first verify a fresh Kubernetes pod resolves the console hostname, then retry the failed CM First Run; if the environment is still absent, rerun phase **8** or create it once with the existing CM-generated `cm.creds`/`cm.args` Job inputs. Active Directory deployments require the equivalent external wildcard DNS record. |
| **Control Plane Health remains Concerning** with `Job cdp/cli is taking more than one hour` and `Job cdp/cli failed to complete` after the console and environment recovered | The terminally failed installer Job remains visible to kube-state-metrics, so Prometheus continues firing `KubeJobCompletion` / `KubeJobFailed`. Playbooks **33/34** now inspect `cdp/cli`; they delete it only after a signed `describe-environment` call confirms `ecs_cdp_environment_name` exists and the Job has failures with no active pod. If environment confirmation fails, automation preserves the Job for diagnostics. Re-run ECS/Data Services, then allow one Prometheus evaluation interval for CM health to clear. Set `ecs_reconcile_stale_cli_job: false` to disable this reconciliation. |
| **FreeIPA partial install** (`ipactl status` → **IPA is not configured** / rc=4; `default.conf` missing but **`/var/lib/ipa`** has **`sysrestore.index`** / **`sysrestore.state`** or install dies with **`FileNotFoundError` [Errno 2]** on **`sysupgrade.state`**, **`/etc/ipa/custodia/custodia.conf`**, or other config paths; or empty **`/var/lib/ipa`** without **`sysrestore.state`**; or `/etc/dirsrv/slapd-*` remains; interactive `ipa-server-install --uninstall` defaults to **no**) | See **Manual `ipa-server-install` after a failed run** under Scenario A (one-liner **`mkdir -p /etc/ipa/custodia .../sysupgrade`** after **`rm -rf`**). On **ipaserver** as **root**: unattended uninstall, then **`rm -rf /var/lib/ipa /etc/ipa`** and **`/etc/dirsrv/slapd-*`** when **`ipactl`** is still not configured. Automation: **`ipa_deep_recovery.yml`** with **`ipa_server_deep_recovery: true`**, then **`12_setup_freeipa_server.yml`** (preflight + **`ipa-server-install`**). Optional: **`-e ipa_server_uninstall_force=true`**. |
| **LDAP port 389/636 in use** (`ipa-server-install`: port 389 already in use; playbook **12** preflight fails while **`ipactl`** not configured) | Leftover **`dirsrv`** / **`/etc/dirsrv/slapd-*`** from partial install. See **Port 389 / 636 conflict** under Scenario A (`ss -tlnp`, stop **`dirsrv@*`**, **`rm -rf /etc/dirsrv/slapd-*`** when not configured). Then **`12b`** + **`12`**. |
| **`ipa-client-install` failed** on one host (Jenkins **IDENTITY** / playbook **16**; task censored by `no_log`; `changed: false`) | Host lacks `/etc/ipa/default.conf` while peers skip (already enrolled). Typical on **new ECS/base workers**: re-run phase **1** (`02_set_hostname.yml`, `03_create_etc_hosts.yml` on **all** hosts), then **`14_setup_dns_records.yml`**, then **`16_setup_identity_client.yml`** (or `--limit pvcecs-workerN`). On the host: `hostname -f`, `getent hosts $(hostname -f)`, `getent hosts ipaserver.<domain>`, `tail -50 /var/log/ipaclient-install.log`. Playbook **16** fails with redacted stderr + log tail when install rc≠0; partial debris triggers **`ipa-client-install --uninstall --unattended`** before retry (see recovery steps under **`zlib.error`**). |
| **`Fail with Kerberos kinit diagnostics`** on one client (Jenkins **IDENTITY** / **`join_freeipa_client.yml`**; admin **`kinit` task `no_log`**) | Install was **skipped** (`/etc/ipa/default.conf` present) or finished earlier in the play; both host keytab and admin **`kinit` returned rc≠0**. On the host as **root**: `export KRB5CCNAME=FILE:{{ ipa_kerberos_ccache_path }}` (default **`/root/.ansible-ipa-krb5cc`**); `klist`; `test -f /etc/ipa/default.conf`; `getent hosts ipaserver.<domain>`; `chronyc tracking`; `kinit -k -t /etc/krb5.keytab host/$(hostname -f)@<REALM>`; if needed `kinit admin` (password = **`ipaadmin_password`** / Jenkins **`ANSIBLE_GROUP_VARS_YAML`**); then `ipa ping`. Re-run **`16_setup_identity_client.yml --limit <host>`**. |
| **`zlib.error`** / **`invalid code lengths set`** during **`ipa-client-install`** schema RPC (`https://ipaserver.<domain>/ipa/json`) | **Cluster-wide on ipaserver**, not worker-specific — older workers already enrolled skip install. Fix **`zz-ipa-caddy-proxy.conf`** (no **`mod_substitute`** on **`/ipa/json`**); **`systemctl reload httpd`** on ipaserver; verify gzip from the worker (`curl` block above); re-run **PORTAL** then **`16_setup_identity_client.yml --limit <host>`**. Uninstall on the worker only if partial **`/var/lib/ipa-client/sysrestore`** or **`/etc/ipa`** debris remains without **`default.conf`**. |
| **FreeIPA client partial install** (`default.conf` missing; **`sysrestore.index`** / **`sysrestore.state`** or deployment-specific **`/etc/ipa/ca.crt`** remains; retry says *already configured*) | On worker: **`ipa-client-install --uninstall --unattended`** when sysrestore markers exist (or re-run playbook **16**, which detects them via **`detect_ipa_client_install_state.yml`**). Ordinary package-created `/etc/ipa` entries do not trigger uninstall. Server-side **`sanitize_ipa_paths_before_fresh_install.yml`** applies to **ipaserver** playbook **12** only, not clients. |
| Stale `default.conf` (`ipactl` rc=4 / "IPA is not configured", install was skipped) | Playbook **12** removes lone stale `/etc/ipa/default.conf` when no partial debris, then runs `ipa-server-install`. Unattended uninstall is limited to forced or confirmed partial/broken states; it is skipped on healthy configured IPA and clean new hosts. Manual: `rm -f /etc/ipa/default.conf` only if `ipactl status` shows not configured and there is no `/etc/ipa/ca.crt` / DS data; then re-run playbook **12**. |
| FreeIPA configured but stopped (`default.conf` present, `ipactl` healthy, services not RUNNING) | Playbook **12** skips `ipa-server-install` and runs `ensure_ipa_kdc_services.yml` (`systemctl start ipa`, then `ipactl start` if needed). Manual: `systemctl start ipa` or `ipactl start` on ipaserver. |
| CM Kerberos/KDC not enabled (`kerberized=false`) | Playbook **30** waits up to `cm_krb_kerberized_wait_retries × cm_krb_kerberized_wait_delay` (default 300s) then fails with `kerberosInfo` details. **FreeIPA:** on ipaserver `ipactl status` (krb5kdc RUNNING); re-run `12_setup_freeipa_server.yml` then `30_setup_cm_krbs.yml`. **AD:** set `ad_kdc_host` (not empty). **CM:** confirm `importAdminCredentials` in `cloudera-scm-server.log`; Kerberos REST must use HTTPS `:7183` when Auto-TLS is on. **Manual UI:** Administration → Settings → Kerberos — set realm, KDC type/host, import Account Manager principal/password, Save, restart CM Server. |
| CM Kerberos UI warns on **rc4-hmac** / weak crypto | Set `krb5_enc_types` to `aes256-cts aes128-cts` (default). Re-run `12` + `30`; regenerate Kerberos credentials in CM. See **Kerberos encryption types (AES)** above. |
| **ZooKeeper has 0 Servers** (Stop Cluster / Deploy Client Config after KDC) | ZK **service** exists but no **Server** roles — common on clusters created before host template `service: ZOOKEEPER` fix or when **31** skipped create. Add **Server** on `base-workers` in CM, or delete base cluster and re-run **31**. See **ZooKeeper placement** under step 7. Kerberos enablement (`30_setup_cm_krbs.yml` / manual KDC) is separate; fix ZK roles first. **Stop Cluster** can remain blocked until ZK has at least one Server role. |
| CM **Hosts** — **Last Heartbeat** stale (~minutes), all **Commissioned** | **Agent → CM Server** path (heartbeat is not Host Monitor). Check `cloudera-scm-agent`, `server_host` FQDN, `use_tls` after **27**, SG **7182/7183** agent→manager. Re-run **`reconcile_cm_agents.yml`** or **27** (agent reconcile play). Chrony: **07_prereq_setup_002.yml**. |
| CM **Hosts** — **Tags** empty | Expected until tags are set (automation: **28** with `cm_host_tags_enabled`, or CM UI). |
| CM **Hosts** — load/disk/memory sparse | **Host Monitor** (CMS). Re-run **29** when Service Monitor / Host Monitor unhealthy; see REFERENCE CMS troubleshooting. |
| ZooKeeper/Ozone canaries fail after Auto-TLS while service clients authenticate successfully | Distinguish a transient ZooKeeper restart or stopped Ozone endpoint from stale CMS trust. ZooKeeper JMX `Broken pipe` / `bad_certificate` on port 9010 means Service Monitor lacks its Auto-TLS client identity even when the quorum and application clients are healthy. Re-run **28** or **31**: automation configures the MGMT truststore plus JVM `javax.net.ssl.keyStore*` / `trustStore*` options in Service Monitor `firehose_java_opts`, then restarts CMS. Fresh CMS, CM Auto-TLS changes, and an unfinished base-cluster First Run force one identity update even when CM redacts the existing Java options; ordinary reruns remain no-op. `mgmt_ssl_client_safety_valve` is Reports Manager-only and does not repair Service Monitor JMX. Ozone `Connection refused` instead means its OM/SCM endpoint is not listening; inspect those roles rather than rotating Kerberos credentials. |
| CM agent identity or Auto-TLS certificate uses an IP/intermittent FQDN on IPv4-only hosts | Play **24** now pins `[General] reported_hostname` to the inventory FQDN, verifies `hostname -f`, and requires IPv4 resolution before starting/restarting the agent. If this changes on an existing Auto-TLS deployment, play **27** stops instead of taking its no-op path. Review the hostnames, then run **27** once with `-e cm_autotls_force_run=true` to regenerate CMCA/certificates; the success path clears the remediation markers. |
| DNS not persisting on Ubuntu | DNS is applied via netplan — see [REFERENCE.md](REFERENCE.md#dns-configuration) |
| CM install fails on Ubuntu | Set `cm_repo_username` / `cm_repo_password`; use `cm_repo_source: public` or `internal` (apt mirror on cldr-mngr) |
| CDH parcel download fails | Ensure worker facts exist (run phase 1 first). Set `cdh_parcel_os_suffix: noble` or `jammy` for Ubuntu workers, `el8`/`el9` for RHEL |
| PostgreSQL listens on 127.0.0.1 only | Re-run `23_setup_postgres.yml` (uses `pg_ctlcluster restart` on Ubuntu) or `pg_ctlcluster 18 main restart` |
| SSH restart fails on Ubuntu | Fixed in `00_setup_ssh_preqs.yml` — uses `ssh` service instead of `sshd` |
| AWS vs bare metal DNS wrong | Set `deployment_environment: aws` or `baremetal` explicitly |
| IPA external DNS / forwarders wrong on AWS | Default **`dns_forwarders: no`** uses **VPC `--forwarder`** on fresh **`ipa-server-install`** (via **`set_dns_facts`** + **`resolve_ipa_install_dns_forwarders`**). Existing servers skip install but playbook **12** runs **`ipa dnsconfig-mod`** when VPC mode applies. Force **`--no-forwarders`**: **`dns_forwarders: no-forwarders`** or **`ipa_server_install_use_vpc_dns_forwarder: false`**. |
| NetworkManager restart failed | Fixed in `03_create_etc_hosts.yml` — pull latest `main` |

---

## Quick reference — playbook order

```
00        SSH prerequisites (00_setup_ssh_preqs.yml)
01-09     OS prerequisites
10        Deployment portal bootstrap
11        Identity router (FreeIPA or AD, auto-detected)
12-19     FreeIPA/AD server, DNS, network, client, wildcard
20-24     CM repos/install + PostgreSQL + CM server/agents
25        Verify CM
26        CM license
27-30     Auto-TLS, CMS, LDAP, Kerberos
31        Base cluster; rechecks Auto-TLS and converges cluster Kerberos
32        Monitoring stack
33-34     ECS cluster + data services
35        Portal refresh
36-37     EC2 start/stop automation (ipaserver)
99        Cleanup (destructive)
```

See [`RUN_ORDER.md`](RUN_ORDER.md) for the full sequential index and Jenkins stage mapping.

### Migration: renumbered/de-numbered playbooks (2026-09)

Four playbooks that duplicated another playbook's numeric prefix (`00_*` had three files, `25_*` had two, and `12_*`/`12b_*` collided/sorted unpredictably) were renamed. None of them own a distinct mainline `pvc_setup.sh` sequence slot — they are either always-imported helpers or optional/manual tools — so they were de-numbered instead of assigned a new number. This is a rename only; no task logic changed.

| Old filename | New filename | Notes |
|---|---|---|
| `00_ensure_collections.yml` | `ensure_collections.yml` | Imported by every numbered playbook; still runnable standalone |
| `00_detect_identity.yml` | `detect_identity.yml` | Still runs immediately before `11_identity_setup.yml` in `pvc_setup.sh` phase 2 |
| `12b_ipa_deep_recovery.yml` | `ipa_deep_recovery.yml` | Optional recovery helper before playbook **12**; unchanged behavior/vars (`ipa_server_deep_recovery`) |
| `25_reconcile_cm_agents.yml` | `reconcile_cm_agents.yml` | Optional agent reconcile helper; unchanged behavior/vars |

If you have scripts, cron jobs, or forks that invoke any of the old filenames directly (`ansible-playbook -i inventory.ini 00_detect_identity.yml`, etc.), update them to the new filename — `pvc_setup.sh`, Jenkins, and every in-repo doc/reference were updated in the same commit. See [`RUN_ORDER.md` → Migration: renumbering duplicate prefixes](RUN_ORDER.md#migration-renumbering-duplicate-prefixes-2026-09) for the full rationale.
