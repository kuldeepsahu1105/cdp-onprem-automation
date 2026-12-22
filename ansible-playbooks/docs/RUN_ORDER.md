# Playbook run order

Numbered playbooks **10–35** follow **deployment work order** (same sequence as `pvc_setup.sh` and Jenkins). Most sequence numbers have one entry point; **34** intentionally groups the two ECS follow-up actions (post-install and Data Services), while **35** groups portal access sync and full portal refresh. Router playbooks import sub-playbooks with higher numbers in the same phase (for example `11_identity_setup.yml` imports `12`–`19`). Playbooks with no fixed position of their own (always-imported libraries, optional/manual troubleshooting helpers) are **unnumbered**: `ensure_collections.yml`, `detect_identity.yml`, `ipa_deep_recovery.yml`, `reconcile_cm_agents.yml`.

Always follow **`pvc_setup.sh`** / **Jenkins** stage order for production runs.

## Table of contents

- [Jenkins and pvc_setup sequence](#jenkins--pvc_setupsh-sequence)
- [Mandatory vs optional phases](#mandatory-vs-optional-phases)
- [Avoiding duplicate work](#avoiding-duplicate-work-within-a-run)
- [Sequential index](#sequential-index-1035)
- [Prerequisites and helpers](#prerequisites-0109-and-helpers)
- [Migration notes](#migration-renumbering-duplicate-prefixes-2026-09)
- [Old to new filename map](#old--new-filename-map)

## Jenkins / `pvc_setup.sh` sequence

| Order | Jenkins stage | `DEPLOY_PHASE` | Playbooks (in run order) |
|------:|-----------------|----------------|---------------------------|
| 1 | VALIDATE | — | (outside Ansible) |
| 2 | TERRAFORM | — | inventory generation |
| 3 | PREREQS | `1` / `prereq` | SSH: `00_setup_ssh_preqs` → `01`–`09` (`00` only on PREREQS / `all`; override with `ANSIBLE_RUN_SSH_PREQS`) |
| 4 | PORTAL | `portal` | `10_setup_deployment_portal` only (Caddy, pgAdmin, index); never discovers, verifies, enrolls, or manages monitoring services |
| 5 | IDENTITY | `2` / `identity` | `11_identity_setup` (`12` → packages → `13` → `14` DNS records → `19` wildcard → `16` clients; imports `detect_identity.yml` first) |
| 6 | CM_INSTALL | `3` / `cm` | `20`/`22` → `23`–`24` → `25`–`26` (CM API/UI direct on cldr-mngr `:7180`/`:7183`; no Caddy) |
| 7 | CM_TLS_KRB_LDAP | `cm_tls` | `27` → `28` → `29` → `30` (requires `04_setup_autossh` from PREREQS) |
| 8 | CDH_INSTALL | `cdh` | `31_setup_base_cluster` (see [RUNBOOK.md](RUNBOOK.md) — CM First Run sub-step order inside **31**) |
| 9 | MONITORING | `monitoring` | `32_setup_monitoring_stack` only; requires an existing portal/Caddy foundation and updates only the monitoring routes/index it owns |
| — | (manual) | — | `38_setup_ecs_radar.yml` reconciles the optional Radar dashboard on an existing ECS cluster; then run `35_refresh_deployment_portal.yml` |
| 10 | ECS_INSTALL | `5` / `ecs` | `33_setup_ecs_cluster` (reconciles `19_setup_wildcard` first) and requires a healthy Management Console before success; legacy standalone runs retain inline post-install behavior |
| 11 | ECS_POST_INSTALL_TASKS | `8` / `ecs_post_install` | Recheck console health, then `34_setup_ecs_post_install` credentials/IAM/LDAP work → full `35_refresh_deployment_portal` when PORTAL is selected |
| 12 | ECS_DATA_SERVICES | `7` / `dataservices` | `34_setup_ecs_data_services` (CDW/CDE/CAI/Model Registry only) → full portal refresh when PORTAL is selected |
| 13 | STARTSTOP_AUTOMATION | — | `37_run_ipaserver_ec2_startstop.yml` on ipaserver (script installed by `36` / IDENTITY phase) |
| 14 | DESTROY_STACK | `destroy_stack` | optional `99_cleanup.yml` → `clone_and_run_terraform_destroy.sh` (`DESTROY_STACK_CONFIRM`) |
| — | (manual) | `6` / `portal_refresh` | Explicit `35_refresh_deployment_portal` rerun (CDH/ECS lifecycle stages also refresh automatically when PORTAL is selected) |

**Full local flow:** `DEPLOY_PHASE=all ./pvc_setup.sh` = phases 1 → portal (`10`) → identity → CM → cm_tls → CDH → monitoring (if enabled) → ECS.

**Portal refresh:** Bootstrap (`10`) runs only on `DEPLOY_PHASE=portal` (Jenkins **PORTAL**). A deliberate `DEPLOY_PHASE=6` / `portal_refresh` still runs the full `35_refresh_deployment_portal.yml`. Non-portal phases update portal credentials/routes only when the Jenkins **PORTAL** stage is explicitly selected in the same lifecycle or `DEPLOYMENT_PORTAL_REFRESH=true`; selecting ECS phases alone never invokes portal or monitoring work.

```mermaid
flowchart LR
  V[VALIDATE] --> T[TERRAFORM]
  T --> P[PREREQS 00-09]
  P --> Portal[PORTAL 10]
  Portal --> I[IDENTITY 11-19]
  I --> CM[CM_INSTALL 20-26]
  CM --> Sec[CM_TLS_KRB_LDAP 27-30]
  Sec --> CDH[CDH_INSTALL 31]
  CDH --> Mon[MONITORING 32]
  Mon --> ECS[ECS_INSTALL 33]
  ECS --> Post[ECS_POST_INSTALL_TASKS 34]
  Post --> Data[ECS_DATA_SERVICES 34]
  Portal -. idempotent rerun .-> Refresh[PORTAL REFRESH 35]
  ECS -. access sync .-> Refresh
```

Select only the stages needed for a rerun. Jenkins preserves saved parameter
values, but ECS Data Services toggles are ignored unless
`ECS_DATA_SERVICES` is selected.

## Mandatory vs optional phases

| `DEPLOY_PHASE` | Required for a working cluster? | Notes |
|----------------|----------------------------------|-------|
| `1` / `prereq` | **Mandatory** — first run only | OS prereqs; `00_setup_ssh_preqs` also gates root SSH mesh needed by `27_setup_cm_autotls` later |
| `portal` | Optional | Skippable entirely with `DEPLOYMENT_PORTAL_ENABLED=false`; still recommended for pgAdmin/monitoring/IPA UI links |
| `2` / `identity` | **Mandatory** | FreeIPA or AD must exist before CM Kerberos/LDAP (`cm_tls` phase) |
| `3` / `cm` | **Mandatory** | CM server/agents/DB — everything after depends on it |
| `cm_tls` | **Mandatory for Kerberos/LDAP-secured clusters**; skippable only for throwaway/manual-TLS clusters | Requires **CM_INSTALL** / play 23 to have installed and initialized PostgreSQL. Order inside this phase (`27→28→29→30`) is fixed — do not reorder or split without re-reading `VARIABLE_CONTRACTS.md` |
| `cdh` | **Mandatory** | Requires **CM_INSTALL** / play 23 to have installed and initialized PostgreSQL; installs the base CDH cluster (HDFS/YARN/ZK) |
| `monitoring` | Optional | Gated by `MONITORING_STACK_ENABLED` (default true); safe to skip |
| `5` / `ecs` | Optional | Only when ECS is part of the deployment |
| `6` / `portal_refresh` | Optional, idempotent | Re-render/re-verify portal content; safe to run repeatedly |
| `7` / `dataservices` | Optional | CDW/CDE/CAI on top of ECS |
| `destroy_stack` | Manual only | Never part of `all`/`full` |

Re-running a **mandatory** phase is safe (every numbered playbook is idempotent against live CM/FreeIPA/OS state) but re-running it *unnecessarily inside the same `pvc_setup.sh` invocation* is the waste this doc's [Avoiding duplicate work](#avoiding-duplicate-work-within-a-run) section tracks — prefer running each mandatory phase **once per `pvc_setup.sh` invocation** and let optional refresh phases (`6`, `DEPLOYMENT_PORTAL_REFRESH=true`) handle re-verification.

## Avoiding duplicate work within a run

`pvc_setup.sh` and the numbered playbooks already share several "already done" facts so that combining or re-running steps does not redo expensive work. When adding a new phase or playbook, reuse these instead of introducing a new probe/import that runs unconditionally:

| Mechanism | Scope | Prevents |
|-----------|-------|----------|
| `--skip-tags collections` (set by `pvc_setup.sh run_playbook`) | Across every `ansible-playbook` process in one `pvc_setup.sh` invocation | Re-running `ansible-galaxy collection install` per playbook (collections are ensured once at wrapper start) |
| `ansible_collections_ensured_this_run` (`common_tasks/ensure_ansible_collections.yml`) | Within one `ansible-playbook` process | Router playbooks (`11`, `20`, `37`) that import `ensure_collections.yml` directly *and* import sub-playbooks which import it again — the Galaxy check now runs once per process even when `--skip-tags collections` is not used (standalone runs) |
| `cm_api_context_resolved_this_play` (`common_tasks/resolve_cm_api_probe_context.yml`) | Within one `ansible-playbook` process (persists across plays targeting `localhost`) | Re-running the CM manager reachability + bind-address discovery (`resolve_cm_connect_host.yml` + `select_cm_api_probe_host.yml`) more than once per process |
| `cm_api_url` / `cm_api_version` / `cm_api_discovery_succeeded` early-exit (`common_tasks/set_cm_api_url.yml`) | Within one `ansible-playbook` process | Re-running the `/api/version` HTTP+HTTPS probe loop when a prior play in the **same process** already resolved it (this is why `pvc_setup.sh` runs `25_verify_cm.yml 26_setup_cm_license.yml` as one `ansible-playbook` call — `26` reuses `25`'s already-resolved `cm_api_url`) |
| `11_identity_setup.yml` importing `detect_identity.yml` itself | `pvc_setup.sh` no longer also calls `detect_identity.yml` standalone in `run_phase_2` | A guaranteed double run of the identity-provider assert/debug on every identity-phase run |
| Deterministic selected-stage dispatch | Jenkins `SELECTED_ANSIBLE_STAGES` or local `DEPLOY_PHASE=all` | Normalizes aliases/case/whitespace, removes duplicates, and runs each selected stage once in the role branch's fixed order. No stage implicitly adds PORTAL or MONITORING; select prerequisites explicitly. |
| EC2 start/stop installer ownership | PORTAL defers play **36** when IDENTITY follows in the same selected pipeline | Running the same package/template install in both PORTAL and IDENTITY |

**Known, intentional process boundaries:** `27_setup_cm_autotls.yml` remains a separate `ansible-playbook` process because it can replace TLS material and restart CM. After that stable boundary, the wrapper runs `28_setup_cm_cms.yml`, `29_setup_cm_ldap.yml`, and `30_setup_cm_krbs.yml` in one process so LDAP and Kerberos reuse the CMS-resolved CM API endpoint instead of repeating discovery. Every numbered playbook remains independently runnable for targeted recovery. Likewise, `validate_ansible_ssh_reachability.yml` deliberately re-probes SSH reachability in `00`, `10`, `32`, and `35` even when their target host groups overlap — it is a cheap fail-fast guard against the exact "SSH timeout" symptom in `docs/OPERATIONS_GUIDE.md`, not a redundant check to remove.

## Sequential index (10–35)

| # | Playbook | Notes |
|---|----------|--------|
| 10 | `10_setup_deployment_portal.yml` | Ops portal bootstrap via `roles/deployment_portal` (Caddy edge `deployment_portal_http_port`, default **81** — portal, pgAdmin, monitoring, IPA; not CM/ECS) |
| 11 | `11_identity_setup.yml` | Identity **router** |
| 12 | `12_setup_freeipa_server.yml` | FreeIPA server (skipped for AD) |
| — | `ipa_deep_recovery.yml` | Optional IPA detect/recover/sanitize before **12** (`ipa_server_deep_recovery: true`) |
| 13 | `13_update_resolv_conf.yml` | resolv.conf / netplan |
| 14 | `14_setup_dns_records.yml` | FreeIPA DNS (skipped for AD) |
| 15 | — | Removed: RHEL 8/9/10 DNS persistence is owned by NetworkManager configuration in playbook 13; `/etc/sysconfig/network` is not authoritative |
| 16 | `16_setup_identity_client.yml` | FreeIPA or AD client |
| 17 | `17_setup_freeipa_client.yml` | FreeIPA only (manual) |
| 18 | `18_setup_ad_client.yml` | AD only (manual) |
| 19 | `19_setup_wildcard.yml` | `*.apps` wildcard (FreeIPA) |
| 20 | `20_setup_cm_repos.yml` | CM repo **router** |
| 21 | `21_setup_internal_repo.yml` | Internal mirror web server |
| 22 | `22_download_repos.yml` | Archive / mirror content |
| 23 | `23_setup_postgres.yml` | PostgreSQL for CM |
| 24 | `24_start_cm.yml` | CM server + agents |
| 25 | `25_verify_cm.yml` | Verify CM |
| — | `reconcile_cm_agents.yml` | Optional agent reconcile (also at end of **27**) |
| 26 | `26_setup_cm_license.yml` | License / trial |
| 27 | `27_setup_cm_autotls.yml` | Auto-TLS (+ agent reconcile; CMS trust/restart when MGMT already exists) |
| 28 | `28_setup_cm_cms.yml` | CMS (Cloudera Management Service) — **before LDAP/Kerberos** |
| 29 | `29_setup_cm_ldap.yml` | LDAP (`external_auth` in Labs) |
| 30 | `30_setup_cm_krbs.yml` | Kerberos — **last** in `cm_tls` phase |
| 31 | `31_setup_base_cluster.yml` | CDH base cluster |
| 32 | `32_setup_monitoring_stack.yml` | Grafana / Prometheus |
| 33 | `33_setup_ecs_cluster.yml` | ECS cluster |
| 34 | `34_setup_ecs_post_install.yml` | ECS console recheck, IAM credentials/roles, optional LDAP/admin permissions |
| 34 | `34_setup_ecs_data_services.yml` | CDW / CDE / CAI / Model Registry (optional) |
| 35 | `35_sync_deployment_portal_access.yml` | Existing portal credential/access sync only via `roles/deployment_portal` |
| 35 | `35_refresh_deployment_portal.yml` | Portal re-render only via `roles/deployment_portal` |
| 36 | `36_install_ipaserver_ec2_startstop.yml` | EC2 start/stop script on ipaserver (end of IDENTITY / `pvc_setup` phase 2) |
| 37 | `37_run_ipaserver_ec2_startstop.yml` | Run start/stop/describe via script (Jenkins `STARTSTOP_AUTOMATION`) |

## Prerequisites (01–09) and helpers

| Playbook | Notes |
|----------|--------|
| `00_setup_ssh_preqs.yml` | First in wrapper — the only playbook that still uses prefix `00` |
| `ensure_collections.yml` | Unnumbered — imported by every numbered playbook; no fixed position in the sequence |
| `detect_identity.yml` | Unnumbered — imported by `11_identity_setup.yml` as its first play (no free number between `10` and `11`) — `pvc_setup.sh` does not also invoke it standalone (see [Avoiding duplicate work](#avoiding-duplicate-work-within-a-run)) |
| `01`–`09` | OS prerequisites (`04_setup_autossh.yml` in phase 1 after `03_create_etc_hosts`); compatibility playbooks delegate implementation to `roles/prereq_*` |
| `99_cleanup.yml` | Teardown |
| `unused_legacy_cm_service_enable.yml` | Unused; prefer `28_setup_cm_cms.yml` |

### Role architecture and compatibility entry points

The PREREQS implementation is organized under `roles/prereq_*`. Numbered
playbooks `00_setup_ssh_preqs.yml` through `09_verify_os_prereqs.yml` remain
the supported orchestration entry points and preserve their original play
names, host patterns, play order, privilege escalation, play vars, and
`ensure_collections.yml` import. `pvc_setup.sh`, Jenkins, and direct
`ansible-playbook` invocations continue to call those filenames; roles are
implementation units, not replacements for the compatibility playbooks.

Multi-play sequencing remains visible in the wrappers. In particular,
`04_setup_autossh.yml` keeps generate/fetch/distribute as three plays and
`07_prereq_setup_002.yml` keeps each original host-targeting boundary while
selecting task files from `prereq_system_tuning`.

The PORTAL implementation is organized under `roles/deployment_portal`.
Playbooks `10_setup_deployment_portal.yml` and
`35_refresh_deployment_portal.yml` remain compatibility orchestrators and
retain the localhost fact build, ops-host portal sync, and localhost Tier B
verification as distinct plays. Monitoring exporter enrollment and container
management belong only to playbook `32_setup_monitoring_stack.yml`. Legacy
`common_tasks/<portal-task>.yml` paths remain as role-import compatibility
shims for monitoring, identity, ECS, and manual callers.

The IDENTITY implementation is organized under `roles/identity`. Router
`11_identity_setup.yml` preserves its literal imported-playbook order, while
numbered playbooks `12`–`19`, `detect_identity.yml`, and
`ipa_deep_recovery.yml` retain their original play definitions and delegate
only task implementation to the role. Identity-owned `common_tasks` paths
remain static compatibility shims for CM security, ECS, portal, and manual
callers. FreeIPA/AD routing, localhost facts, client host expressions,
delegation, and `vars_files` therefore remain owned by the compatibility
entry points.

The CM_INSTALL implementation is organized under `roles/cm_install`.
Repository router `20_setup_cm_repos.yml` continues to import compatibility
playbooks `21` and `22` literally; playbooks `23`–`26` retain every original
play boundary and delegate task bodies to the role. Install-owned
`common_tasks` paths remain static compatibility shims for CM security and
CDH callers. The wrapper still invokes `25_verify_cm.yml` and
`26_setup_cm_license.yml` in one `ansible-playbook` process so localhost API
facts are reused.

The CM security implementation is organized under `roles/cm_security`.
Playbooks `27`–`30` retain all twelve original play boundaries, including
Auto-TLS agent restart waves, serial execution, the FreeIPA KDC play, and
localhost fact reuse. The shared CM API discovery/transport, restart, TLS,
CMS, LDAP, and Kerberos implementations now live in this role; their
`common_tasks` paths remain static compatibility shims for CM_INSTALL, CDH,
ECS, cleanup, and manual callers. Generic OS facts, inventory validation,
controller reachability, identity-owned KDC tasks, and install-owned package
or PostgreSQL tasks remain in their existing shared/owning locations.

The CDH/base-cluster implementation is organized under
`roles/cdh_base_cluster`. Playbook `31_setup_base_cluster.yml` retains its
collection-bootstrap play and localhost cluster-orchestration play as
separate boundaries. The role owns the cluster specification, Knox safety
valve, service dependency/configuration, First Run and recovery, HDFS,
Kerberos, Auto-TLS, Ranger, Ozone, and health-verification tasks. CDH-owned
`common_tasks` names remain static compatibility shims; generic collection
installation and CM module endpoint helpers continue in `common_tasks`, while
CM security/install helpers continue through their owning role shims.

The MONITORING implementation is organized under `roles/monitoring`.
Playbook `32_setup_monitoring_stack.yml` retains its localhost portal-context
play, literal `enroll_monitoring_exporters.yml` import, and ops-host deployment
play. The exporter helper keeps its four host/play boundaries and
`vars_files`. Monitoring owns node_exporter, process_exporter, and host
cAdvisor implementations and service templates; deployment-portal context,
content sync, and scrape-target rendering continue through portal-role
compatibility shims.

The ECS implementation is organized under `roles/ecs`. Playbooks `33` and
`34` retain their three original play boundaries and delegate only task
implementation. ECS-owned phased cluster, IAM, control-plane, LDAP, data
service, and Caddy-sync helpers retain static `common_tasks` shims. Generic
Cloudera collection/module helpers and portal/CM role shims remain externally
owned.

## Migration: renumbering duplicate prefixes (2026-09)

Four playbooks previously duplicated a numeric prefix with another, unrelated playbook (`00_*` had three files, `25_*` had two, and `12_*`/`12b_*` used a letter suffix that **sorts before** its own `12_` file under common UTF-8 locales — `ls` in `en_US.UTF-8` prints `12b_ipa_deep_recovery.yml` before `12_setup_freeipa_server.yml`, inverting the intended order). None of the four own a distinct mainline `pvc_setup.sh` sequence slot (they are either always-imported libraries or optional/manual helpers), so they were **de-numbered** rather than assigned a new colliding or ambiguous number. This is a **rename only** — no task/behavior changes, no cascading renumber of any other playbook.

| Old | New | Why |
|-----|-----|-----|
| `00_ensure_collections.yml` | `ensure_collections.yml` | Always-imported Galaxy-collection helper, not a distinct sequence position — duplicated prefix `00` with two unrelated playbooks |
| `00_detect_identity.yml` | `detect_identity.yml` | Identity-phase preamble run immediately before `11_identity_setup.yml`; no free number exists between `10` (portal) and `11` (identity router) — duplicated prefix `00` |
| `12b_ipa_deep_recovery.yml` | `ipa_deep_recovery.yml` | Optional/manual IPA recovery helper, not run by `pvc_setup.sh`/Jenkins by default; letter suffix collided with `12_setup_freeipa_server.yml` and sorted before it in most locales |
| `25_reconcile_cm_agents.yml` | `reconcile_cm_agents.yml` | Optional/manual CM agent reconcile helper, not run by `pvc_setup.sh`/Jenkins by default; duplicated prefix `25` with `25_verify_cm.yml` (the actual mainline step) |

**Compatibility:** All references were updated repo-wide in the same change (`pvc_setup.sh`, docs, `common_tasks/*`, `group_vars/all.yml`). Run `git log --follow -- ansible-playbooks/<new-name>.yml` to see history under the old name. No wrapper stubs were left behind — these four files were never invoked by numeric position from Jenkins or `pvc_setup.sh` argument parsing (only by literal filename), so if you have a fork or downstream script invoking an old filename directly, update it to the new filename above.

## Old → new filename map

| Old | New |
|-----|-----|
| `28_setup_deployment_portal.yml` | `10_setup_deployment_portal.yml` |
| `10_identity_setup.yml` | `11_identity_setup.yml` |
| `10_setup_freeipa_server.yml` | `12_setup_freeipa_server.yml` |
| `11_update_resolv_conf.yml` | `13_update_resolv_conf.yml` |
| `12_setup_dns_records.yml` | `14_setup_dns_records.yml` |
| `13_update_syscfg_network.yml` | Removed; RHEL 8/9/10 DNS persistence is handled by `13_update_resolv_conf.yml` through NetworkManager |
| `14_setup_identity_client.yml` | `16_setup_identity_client.yml` |
| `14_setup_freeipa_client.yml` | `17_setup_freeipa_client.yml` |
| `14_setup_ad_client.yml` | `18_setup_ad_client.yml` |
| `15_setup_wildcard.yml` | `19_setup_wildcard.yml` |
| `16_setup_cm_repos.yml` | `20_setup_cm_repos.yml` |
| `16_setup_internal_repo.yml` | `21_setup_internal_repo.yml` |
| `17_download_repos.yml` | `22_download_repos.yml` |
| `18_setup_postgres.yml` | `23_setup_postgres.yml` |
| `19_start_cm.yml` | `24_start_cm.yml` |
| `20_verify_cm.yml` | `25_verify_cm.yml` |
| `21_setup_cm_license.yml` | `26_setup_cm_license.yml` |
| `22_setup_cm_autotls.yml` | `27_setup_cm_autotls.yml` |
| `23_setup_cm_krbs.yml` | `30_setup_cm_krbs.yml` |
| `24_setup_cm_cms.yml` | `28_setup_cm_cms.yml` |
| `25_setup_cm_ldap.yml` | `29_setup_cm_ldap.yml` |
| `26_setup_base_cluster.yml` | `31_setup_base_cluster.yml` |
| `29_setup_monitoring_stack.yml` | `32_setup_monitoring_stack.yml` |
| `27_setup_ecs_cluster.yml` | `33_setup_ecs_cluster.yml` |
| `30_setup_ecs_data_services.yml` | `34_setup_ecs_data_services.yml` |
| `31_refresh_deployment_portal.yml` | `35_refresh_deployment_portal.yml` |
| `00_ensure_collections.yml` | `ensure_collections.yml` (2026-09 — see [Migration: renumbering duplicate prefixes](#migration-renumbering-duplicate-prefixes-2026-09)) |
| `00_detect_identity.yml` | `detect_identity.yml` (2026-09) |
| `12b_ipa_deep_recovery.yml` | `ipa_deep_recovery.yml` (2026-09) |
| `25_reconcile_cm_agents.yml` | `reconcile_cm_agents.yml` (2026-09) |
