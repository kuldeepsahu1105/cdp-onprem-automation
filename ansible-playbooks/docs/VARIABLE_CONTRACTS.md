# Ansible variable contracts (portal verify & CM API)

Cross-playbook facts and import order for deployment portal URL verification and Cloudera Manager API probes. **Read this before editing** `verify_*.yml`, `detect_ansible_control_reachability.yml`, `resolve_cm_connect_host.yml`, or portal sync tasks. For upstream Ansible/Caddy/portal patterns, see [`.cursor/LEARNINGS.md`](../../.cursor/LEARNINGS.md) (cloudera-labs reference repos).

Automated checks: `jenkins/scripts/validate-ansible-contracts.sh` (runs from Jenkins `validate-prereqs.sh` after YAML parse).

---

## Playbook import order (portal verify chain)

End-to-end order inside `sync_deployment_portal_content.yml` (used by `10_setup_deployment_portal.yml` and `35_refresh_deployment_portal.yml`):

| Step | Task file | Purpose |
|------|-----------|---------|
| 1 | `deployment_portal_load_host_facts.yml` (playbook, before sync) | Copy `deployment_portal_context`, `caddy_vhost_urls`, access profile/URLs, anchor/IPA/CM FQDNs from `hostvars['localhost']` onto ops host |
| 2 | `sync_deployment_portal_content.yml` | Render templates (including `docker-compose.yml` + `.env` per stack), `manage_ipa_httpd_caddy_proxy_on_ipaserver.yml` on **`[ipaserver]`** when IPA present (apply or remove per **`deployment_portal_ipa_httpd_proxy_enabled`**, default **false**), `docker compose up`, optional monitoring re-sync |
| 3 | `verify_deployment_portal_caddy.yml` | Container + localhost index, then URL tiers |
| 3a | → `detect_ansible_control_reachability.yml` | `_acr_*` inputs; publishes `ansible_control_reach_public_only` on **localhost** (CM probes skipped via `ansible_control_reachability_skip_cm_probes`) |
| 3b | → `resolve_deployment_portal_verify_milestones.yml` | `_portal_verify_milestones_effective`, `deployment_portal_verify_milestones_effective` on localhost |
| 3c | → `verify_deployment_portal_urls.yml` | Tier A printed URLs + Caddy vhost checks (scoped by milestones) |
| 3d | *(moved)* | Tier B no longer runs inside `verify_deployment_portal_caddy.yml` on the ops host |
| 4 | `10_setup_deployment_portal.yml` / `35_refresh_deployment_portal.yml` localhost play | `verify_deployment_portal_external_from_controller.yml` → Tier B from Jenkins when milestones non-empty |

**Playbook-level prerequisites**

- **`10_setup_deployment_portal.yml` / `35_refresh_deployment_portal.yml` play 1 (localhost):** `resolve_deployment_portal_host.yml` runs before the Caddy skip gate so play 2 `hosts:` can template `deployment_portal_host_group_effective` even when Caddy is off. `build_deployment_portal_facts.yml` sets `deployment_portal_context`, `deployment_portal_anchor_inv`, `caddy_vhost_urls`, etc. on localhost when the stack runs.
- **`34_setup_ecs_data_services.yml` optional route refresh (localhost):** `ecs_data_services_sync_portal_routes` gates all portal/Caddy resolution and sync work. It defaults to `true` for direct standalone playbook compatibility; `pvc_setup.sh` passes `true` only when `PORTAL` is selected in the same lifecycle or `DEPLOYMENT_PORTAL_REFRESH=true`. When enabled, the play checks that the portal Compose stack exists, then runs `build_deployment_portal_facts.yml` before `ecs_data_services_sync_caddy.yml`. The sync renders the full `deployment_portal_Caddyfile.j2`, not only the ECS route include, so it requires the same complete Caddy URL/context contract as the main portal playbooks. Disabled or unbootstrapped portal state skips cleanly; refresh failures are reported without changing native ECS endpoints or Data Services provisioning results.
- **Play 2 (ops host):** `deployment_portal_load_host_facts.yml` before any verify — ops host does not rebuild context locally.
- **`deployment_portal_verify_milestones`:** play vars on `10_setup` default `[portal, ipa]`; refresh play sets `deployment_portal_verify_post_cm: true` so empty milestone list becomes `[portal, ipa]`. `resolve_deployment_portal_verify_milestones.yml` always strips `cm` / `cm_tls` — CM URL checks run only in `25_verify_cm.yml`. Tier A/Tier B pgAdmin checks run only when `pgadmin` is in the list.

Standalone external verify (no sync): `verify_deployment_portal_external_from_controller.yml` runs milestones resolve + Tier B only.

---

## Portal verify: required facts before `verify_deployment_portal_urls.yml`

| Fact | Set by | Notes |
|------|--------|-------|
| `deployment_portal_context` | `build_deployment_portal_facts.yml` (localhost) → `deployment_portal_load_host_facts.yml` (ops) | `access.primary/external/vpc`, `ops_host`, portal URLs |
| `deployment_portal_anchor_inv` | `build_deployment_portal_facts.yml` (localhost); verify falls back via `hostvars['localhost'].deployment_portal_anchor_inv` | Inventory name of ops/Caddy anchor host |
| `_portal_verify_milestones_effective` | `resolve_deployment_portal_verify_milestones.yml` | Must run immediately before verify URLs (also imported from `verify_deployment_portal_caddy.yml`) |
| `caddy_vhost_urls` | `build_deployment_portal_facts.yml` | Required for Caddy vhost Tier A checks |
| `ansible_control_reach_public_only` | `detect_ansible_control_reachability.yml` (delegate localhost) | Marks printed portal URLs optional on ops host / Jenkins public profile; read via `hostvars['localhost']` on ops host |
| `deployment_portal_has_ipa`, `deployment_portal_ipa_fqdn`, `deployment_portal_ipa_upstream_host`, `deployment_portal_cm_fqdn`, `deployment_portal_cm_upstream_host` | `build_deployment_portal_facts.yml` + load on ops | IPA Caddy connects to the inventory IP (`private_ip`, then `ansible_host`) while sending `deployment_portal_ipa_fqdn` as the upstream `Host`; portal verify does not gate on CM UI/API probes |
| `deployment_portal_ipa_https_effective` | `build_deployment_portal_facts.yml` + load on ops | True only when IPA HTTPS is requested, Caddy vhosts are enabled, and an IPA host exists; controls the IPA HTTPS vhost |
| `deployment_portal_caddy_https_effective` | `build_deployment_portal_facts.yml` + load on ops | True when IPA HTTPS or the authenticated Radar proxy needs Caddy TLS; gates HTTPS port publication, internal CA wait/export, and firewall access |
| `deployment_portal_ecs_service_id`, `deployment_portal_ecs_cm_links` | `discover_deployment_portal_ecs_cm_links.yml` (optional CM API discovery during portal fact build) | Numeric current ECS service ID and CM-hosted Workloads/Longhorn links. Discovery is non-fatal before CM/ECS exists; browser URL base follows `cm_external_url`, cloud public CM IP, or private/on-prem CM FQDN. |
| `deployment_portal_postgres_fqdn`, `deployment_portal_postgres_connect_host` | `resolve_deployment_portal_host.yml` → `deployment_portal_context.postgresql` | pgAdmin displays the FQDN but connects to `private_ip`, then `ansible_host`, then FQDN fallback because the container may not use cluster DNS |
| Group defaults | `group_vars/all.yml` | e.g. `deployment_portal_http_port`, `deployment_portal_ipa_httpd_proxy_enabled` (default **false** — Caddy-only IPA UI), `ipa_httpd_disable_browser_krb_negotiate` (default **true** — no browser SPNEGO on `/ipa`), `deployment_portal_url_verify_status_codes`, `caddy_vhost_enabled`, `deployment_portal_basic_auth_enabled` (revocable session auth on `/downloads/*`) |
| `deployment_portal_expose_ssh_keys` | `group_vars/all.yml` | `true` (default) or legacy `auto`: request controller SSH key export; export occurs only when `deployment_portal_basic_auth_enabled` is `true`. `false`: disable |
| `deployment_portal_ssh_keys_expose_effective` | `build_deployment_portal_operator_access.yml` (+ sync refresh on localhost) | Resolved boolean: requested SSH key export **and** portal authentication enabled; private keys are never copied into public downloads |
| `deployment_portal_base_master_fqdn`, `deployment_portal_inventory_hosts`, `deployment_portal_ecs_api_cache`, `ipa_caddy_modern_public_url`, `ipa_caddy_legacy_public_url` | `build_deployment_portal_facts.yml` (localhost) → `deployment_portal_load_host_facts.yml` + `deployment_portal_operator_access_facts_from_localhost.yml` | Required by `deployment_portal_operator_access.j2` when play 2 re-renders operator access (sync delegates SSH refresh to localhost but Jinja lookup uses the ops play host namespace). ECS cache parsing runs only for authenticated portal access; unreadable/legacy-folded caches resolve to `{}` instead of failing portal refresh. |

**Jenkins:** check out `main` at or after commit `691b943` (portal operator-access `deployment_portal_postgres_fqdn` fix) before running the PORTAL stage; later commits add the remaining operator-access localhost facts above.

**Internal `_portal_*` facts:** defined in earlier tasks within `verify_deployment_portal_urls.yml` itself — do not combine dependent keys in a **single** `set_fact` task (Ansible key order is undefined). See comment at top of that file.

**hostvars localhost:** anchor and reachability facts are authoritative on localhost even when verify runs on the ops host; prefer `hostvars['localhost'].…` for control-plane profile facts.

---

## CM API chain: CM playbooks only (not deployment portal)

**Admin password API reset:** `ensure_cm_admin_password.yml` runs in **`24_start_cm.yml`** (after first server start) and **`27_setup_cm_autotls.yml`** (before Auto-TLS API). It is **not** imported from portal playbooks or from read-only API probes.

**Probe context:** `resolve_cm_api_probe_context.yml` → **`resolve_cm_api_transport.yml`** (`cm_api_use_https`, `cm_api_probe_https_first`, `cm_api_probe_skip_controller_http`, default `cm_api_port`) → `resolve_cm_connect_host.yml` + `select_cm_api_probe_host.yml`. Plays **25–26** default **`cm_api_use_https: false`** (HTTP **:7180**); set **`cm_autotls_complete: true`** or **`cm_api_use_https: true`** after **27** or for HTTPS-only re-runs. When **`cm_autotls_setup_intent`** is set before probe context (plays **25**, **27**, **28**, and **`prepare_cm_security_api.yml`** for **29–31**), public-controller `http://<EIP>:7180` auth/probes delegate to **cldr-mngr** on its private bind.

Cleanup playbooks set **`cm_api_prefer_https: true`** and force endpoint rediscovery. This probes **:7183** first while retaining HTTP fallback for clusters where Auto-TLS was never enabled. Before any mutation, `resolve_cleanup_cm_api_endpoint.yml` probes the versioned `/clusters` collection; it adopts an HTTP redirect only when the target is HTTPS on the same manager, expected TLS port, and identical API path. Cleanup mutations then use the verified `cm_krb_api_url` and `cm_api_uri_delegate_to`.

Targeted ECS rebuild cleanup (`98_cleanup_cluster_services.yml`, ECS scope) is recovery for an incomplete First Run. It aborts active cluster commands, deletes the incomplete CM services directly (non-Docker services first, Docker last), and then deletes the empty ECS registration instead of submitting CM's normal cluster stop command. The service DELETE API and `cloudera.cluster.service state=absent` do not require a prior service stop; this avoids stop commands that retry forever against workloads First Run never created. Full E2E cleanup retains stop-before-delete behavior.

**Mutation protocol selection:** `resolve_cm_krb_api_url_from_facts.yml`
selects HTTPS only from observed runtime state (`cm_api_use_https`,
`cm_api_https_active`, or `cm_autotls_api_enabled`). Requested configuration
(`cm_autotls_setup_intent` / `autotls_enabled`) is not proof that the HTTPS
listener exists. When live CM configuration reports Auto-TLS disabled, the
resolver replaces any stale HTTPS mutation URL with the working discovered
HTTP endpoint so play **25** can configure parcel repositories before play
**27** enables Auto-TLS.

**Probe result isolation:** delegated-manager and controller HTTP/HTTPS tasks
must not share a `register` target when one task is expected to skip. Ansible
records a skipped result and would overwrite the preceding successful probe,
causing a false HTTPS fallback and red ignored failure after HTTP succeeded.
Controller results are copied to the effective `cm_tls_probe_*` facts only
when the controller task actually executes.

When Jenkins cannot reach a CM API port directly and discovery falls back to a
request delegated to `cldr-mngr`, `cm_api_client_host`, `cm_host`, and the
assembled API URL must remain aligned with the manager-local bind address.
Discovery prefers the manager private IP, then loopback and FQDN fallbacks.
Never replace that address with the manager public IP while
`cm_api_uri_delegate_to` is set; AWS instances may not hairpin to their own
public EIP. URL assembly must run again after delegation is selected, even
when an existing public `cm_api_url` is otherwise syntactically valid.
`fetch_cm_api_version_slug.yml` enforces the same alignment before its
pre-assembly `/api/version` request so version discovery cannot reuse a stale
public `cm_api_probe_host` on `cldr-mngr`. The full-probe block may select the
manager public address only after a successful controller probe and only while
both `cm_api_probe_delegate_to` and `cm_api_uri_delegate_to` are empty; it must
not overwrite a manager-local probe host before delegated HTTP/HTTPS discovery.
Before the full probe block, a delegated manager probe is explicitly aligned
to `cm_host_private`; the API-version slug fetch applies the same rule for
either form of delegation.

**Version variable names:** `cm_version` is the configured Cloudera Manager product/package version from `config.yml` and can have extra-var precedence in Jenkins. Never use it as a `register` target. Play **25** stores `GET /cm/version` in `cm_version_response` and parses the payload into `cm_version_info`; the API slug remains `cm_api_version`.

**`set_cm_api_url.yml`:** HTTP/HTTPS `/api/version` probes → `cm_protocol`, `cm_api_port`; **`assemble_cm_api_url.yml`** (+ **`resolve_cm_api_url_host.yml`**) → **`cm_api_version`**, **`cm_api_url`** (dynamically includes probe context only when `cm_api_probe_host` is unset, so resolved-context reruns do not expand its skipped task chain). URL assembly runs when probes run **or** stored URL/version is missing/invalid (discovery-only skips must not skip assembly). **`fetch_cm_api_version_slug.yml`:** `GET /api/version` → **`cm_api_version`** slug (`v58`, `v59`, …). Used by **`assemble_cm_api_url.yml`** and **`wait_for_cm_api.yml`** (re-fetches before each health wait). **`wait_for_cm_api.yml`** then checks `GET .../cm/version` using **`cm_api_effective_url`** / **`cm_api_url_delegated`** when REST delegates to cldr-mngr (same chain as **`25_verify_cm.yml`** via **`resolve_cm_api_effective_url.yml`**). **`fetch_cm_autotls_api_state.yml`** → **`cm_tls_mode`**, **`cm_api_https_active`**, **`cm_autotls_api_enabled`**, **`cm_agent_use_tls`**, **`cm_autotls_config_flags_unreported`** (generateCmca + agent truststore when `/cm/config` omits flags), then recalculates **`cm_krb_api_url`** from the live state so later mutations cannot retain a stale HTTP endpoint after Auto-TLS. Its conditional URL-host and display imports are dynamic to avoid repeated skipped task expansion. **27** re-fetches after generateCmca / CM restart before **`print_cm_urls.yml`**.

**`configure_cm_parcel_repo_api.yml`:** uses the prepared mutation-safe URL. If CM nevertheless returns its standard HTTP `303` after Auto-TLS, the helper accepts only a same-manager redirect to the expected HTTPS port and exact `/api/<version>/cm/config` path, adopts that HTTPS base for subsequent shared API facts, and retries the read before any parcel configuration mutation.

**Knox Auto-TLS trust host:** `31_setup_base_cluster.yml` is a localhost play with `connection: local`. Before `configure_knox_autotls_client_trust.yml` delegates truststore checks or a CM-agent restart to the base master/Knox host, it registers that inventory host with `ansible_connection: ssh`. Without this override, Ansible can display `-> pvcbase-master(<ip>)` while still executing the delegated shell locally on the Jenkins controller.

**ECS master delegation:** `33_setup_ecs_cluster.yml` also runs its orchestration play on localhost with `connection: local`. Before direct FreeIPA DNS checks, resolver inspection, and later ECS-master operations, it registers the ECS master with `ansible_connection: ssh`. The shared `ecs_wait_control_plane_console.yml` helper repeats that registration before probing the private ECS console from the ECS master, including when called by playbook **34**. Without that override, Ansible can display `localhost -> pvcecs-master(<public-ip>)` while executing `dig`, `cat /etc/resolv.conf`, or the console probe on Jenkins, which cannot reach private cluster addresses.

**ECS Data Services CM API:** `setup_data_services.yml` resolves one manager-local CM API endpoint before SDX, CoreDNS, or service provisioning. `ecs_resolve_cm_api_endpoint.yml` delegates probes to `cm_manager_inventory_host`, prefers HTTPS, and tries the CM private address, inventory private IP, CM FQDN, inventory `ansible_host`, and loopback. Data Context, CDW preflight, credential repair, and CDW diagnostics reuse `ecs_cm_api_base_url`; they must not construct delegated `https://127.0.0.1:7183` URLs because scm-server may bind only to a private/FQDN address. CM Data Contexts are a global `/api/<version>/dataContexts` resource; the selected base cluster belongs in each service entry's `clusterName`, never in a `/clusters/<name>/dataContexts` URL.

**Iceberg REST catalog metering:** `setup_base_cluster.yml` resolves
`base_cluster_metering_v2_supported` before rendering
`base_cluster_cluster_spec.j2`. When Iceberg and `metering_v2` are enabled on a
supported runtime, the specification must contain one `METERINGV2` service and
one `METERINGV2_SERVER` role on the base master/HMS host. Existing-cluster
reconciliation may add this service and role in place, must mark
`base_cluster_required_config_changed`, and must leave the generic runtime
service health gate to require the new service to start without `BAD` health.
Do not replace this topology with an ad hoc HMS directory or disable the
`MeteringHealthWatcher`; absent metering causes the embedded REST catalog to
stop traffic after repeated health-check failures.

**Forward release compatibility:** Runtime fixes discovered on 7.3.4/7.3.4.1
must remain enabled for later releases when they are capability-based or
signature-based. Iceberg Replication, Metering V2, and the HMS
`hive.metastore.catalog.servlet.path=icecli` reconciliation use the
`cdh_version_normalized >= 7.3.3.0` capability gate. Hive Service Monitor
repair is gated by the exact classloader failure signature and its durable
completion marker. Do not replace these with equality checks for 7.3.4.
The only intentional 7.3.4-specific branch is archive normalization from the
three-part alias `7.3.4` to its published `7.3.4.1` directory.

**Delegated CM command waits:** localhost ECS plays must pass `cm_api_command_connection: ssh` with `cm_api_uri_delegate_to: "{{ cm_manager_inventory_host }}"`. The initial CM mutation and every `/commands/<id>` poll must execute through the same manager SSH delegation; otherwise a task included from a `connection: local` play can try the private manager URL from Jenkins and appear stuck even after CM completed the command.

**`27_setup_cm_autotls.yml` generateCmca gate:** captures **`cm_autotls_setup_intent`** from inventory **`autotls_enabled`** (default **`true`** in `group_vars/all.yml`) before **`set_cm_api_url.yml`** (HTTPS probes may also set runtime `autotls_enabled`). After **`fetch_cm_autotls_api_state.yml`**, sets **`cm_autotls_generate_cmca_skip`** (requires **`not cm_autotls_force_run`** when API+truststore complete) and **`cm_autotls_noop_this_run`** (full skip: one debug line, no generateCmca/restart/agent/CMS plays). Identity-change markers are probed across agents only for an existing, unforced Auto-TLS deployment; greenfield/manual-TLS and explicitly forced runs avoid that redundant pre-scan. Manual HTTPS on **`cm_https_port`** with **`autotls_enabled: false`** still skips generateCmca via **`cm_api_https_on_cm_port`**. On successful **`generateCmca`**, **`apply_cm_restart_after_config.yml`** uses **`realign_cm_api_url_after_autotls_restart.yml`** (HTTPS URL rebuild + **`wait_for_cm_api.yml`**, not full **`set_cm_api_url.yml`** probe chain unless **`cm_api_url`** / slug missing). A successful command always enters that single restart path; unreachable no-restart fallback probes are intentionally absent. The post-agent truststore play reuses `cm_autotls_api_enabled` fetched earlier in the same `ansible-playbook` process. Manager-agent restart after scm-server restart is gated by **`cm_scm_server_restart_manager_agent`** (`auto` = Auto-TLS runs only; Kerberos/LDAP scm-server restarts skip manager agent unless `always`). **`assert_cm_api_healthy_for_agent_reconcile.yml`** reuses the same realign path and skips when **`cm_api_health_ok`** is already true after restart. When **`cm_restart_after_autotls_this_run`** or **`autotls_applied_this_run`**, localhost sets **`cm_agent_mandatory_restart_after_autotls_this_run`**; cluster agent restarts run via **`reconcile_cm_agents.yml`** when **`cm_agent_reconcile_after_autotls`** (default true). The **`mandatory_restart_cm_agent_after_autotls.yml`** play runs only when **`cm_agent_reconcile_after_autotls: false`**. Agent reconcile sets **`cm_agents_restarted_after_autotls_this_run`** on localhost after the mandatory wave (when used) so **`restart_cm_agent_if_needed.yml`** does not mass-restart again in the same run. Removed duplicate post-restart verify play that re-imported **`resolve_cm_api_probe_context.yml`** / **`set_cm_api_url.yml`**.

**CM agent host identity before Auto-TLS:** `configure_cm_agent.yml` pins `reported_hostname` to `cm_agent_reported_hostname` (empty default resolves to `cldr_hostname.cluster_domain`) after requiring `hostname -f` to match and `getent ahostsv4` to succeed. A changed setting creates `cm_agent_reported_hostname_change_marker_path`. Initial Auto-TLS issuance proceeds normally. If CM already reports Auto-TLS enabled, play **27** refuses its normal no-op while any marker exists and requires one intentional run with `cm_autotls_force_run=true`; successful `generateCmca` clears all markers. This avoids relying on CM agent FQDN caching/address-family behavior and avoids silently replacing an existing CMCA.

**PostgreSQL prerequisite for CM security:** `assert_postgresql_installed.yml` delegates TCP probes to `postgres_inventory_host` and accepts the first reachable address among the configured psql override, PostgreSQL FQDN, private IP, `ansible_host`, and loopback. Systemd units and `PG_VERSION` files are diagnostic only because package/service names and data paths vary across supported distributions.

**Ranger stale configuration:** Ranger Admin/UserSync REST updates can survive an interrupted play while the later service restart never runs. After cluster startup, `reconcile_ranger_stale_config.yml` reads live Ranger role `configStalenessStatus`; only when any role is not `FRESH`, it restarts the Ranger service, waits for the CM command, and requires every reported role to become `FRESH`. Ranger does not expose a service-level `deployClientConfig` command.

**`28_setup_cm_cms.yml` / `configure_cm_cms_autotls_trust.yml`:** same **`cm_autotls_setup_intent`** capture before **`set_cm_api_url.yml`**. **`cms_autotls_trust_required`** is true when **`cm_cms_configure_autotls_trust`** and (**`cm_autotls_api_enabled`** from CM config **or** setup intent with agent **`cm-auto-global_truststore.jks`** on the CM host). The helper configures the MGMT client truststore and adds JVM-standard `javax.net.ssl.keyStore*` / `trustStore*` options to the Service Monitor `firehose_java_opts`, preserving unrelated Java options. The JVM options are required for mutual-TLS JMX endpoints such as ZooKeeper port 9010; `mgmt_ssl_client_safety_valve` applies only to Reports Manager and must not be used for Service Monitor. Manual TLS (`autotls_enabled: false` in inventory) stays skipped when CM reports HTTPS without Auto-TLS and no agent truststore.

Visible duplicate managed `javax.net.ssl.*` options are drift: the helper removes every managed occurrence and writes one canonical key/truststore option set. Redacted password-bearing values remain untouched unless lifecycle reconciliation or an explicit password repair is requested.

**Hive Metastore canary:** `install_cm_server.yml` applies `reconcile_cm_servicemonitor_hive_parent_jars.yml` immediately after the CM packages are installed, before CM or Service Monitor starts. The helper disables only `cloudera-manager-daemons`-owned top-level providers of `HiveConf.class` and `HiveMetaStoreClient.class` after confirming either an exact Runtime provider or CM's versioned `cdh7-hive-client-*-shaded.jar` bridge; CM 7.13.5 uses regular package files while older packages may use symlinks, and manager-only hosts need not have `/opt/cloudera/parcels/CDH`. Package reinstalls are reconciled idempotently. Play **31** repeats the invariant before the CMS restart decision and includes any change in that restart gate. Then, before the ordinary service-health gate, `repair_hive_servicemonitor_canary.yml` requires every HMS role's `HIVEMETASTORE_CANARY_HEALTH` to become `GOOD`. This ordering is required because the canary itself makes Hive `CONCERNING`; the generic gate must not prevent the targeted diagnostic/recovery path from running. A `STARTED` HMS role or merely `CONCERNING` Hive service is not sufficient. A non-GOOD canary first restarts CMS once so Service Monitor reloads Hive client configuration changed by HMS/Iceberg reconciliation, then polls again. Only exact remaining Service Monitor Hive classloader signatures trigger the same shared reconciliation helper. Runtime bootstrap and parcel jars remain untouched so one child loader owns the matching Hive and Hadoop classes. The marker records the installed CM NEVRA, active Runtime parcel, suffix, and changed links. Other canary failures fail with CM health and class-provider diagnostics; automation must never add Hadoop jars to the CMS launch classpath or disable the canary.

**CM agent Java runtime:** `configure_cm_agent_java_home.yml` pins `/etc/default/cloudera-scm-agent` `JAVA_HOME` to the configured `java_version`. Selecting `/usr/bin/java` alone is not sufficient because the CM agent launches Service Monitor and other managed roles from its own environment. Play **24** applies this to every agent; play **31** reconciles the manager agent before CMS convergence, restarts that agent only when `JAVA_HOME` changes, and includes the change in the CMS restart gate so Service Monitor is relaunched on the supported JVM.

All canary polls evaluate their per-role templates through task-local variables,
which are re-rendered from the registered response on every retry. Keep `until`
entries as plain Boolean expressions, without Jinja delimiters or block statements.

**CM UI:** Cloudera Manager **`frontend_url`** is not set via Caddy. Portal index and Jenkins list **direct** `https://cldr-mngr.<domain>:7183` (or `:7180`). Optional `cm_external_url` in `group_vars` sets `cm_frontend_url_effective` only when you need a custom published URL.

| Fact | Set by |
|------|--------|
| `ansible_control_reachability_effective`, `ansible_control_reach_public_only` | `detect_ansible_control_reachability.yml` (localhost) |
| `_acr_*` | Same file; transient inputs — do not use in `when:` across other task files |
| `cm_api_connect_host` | Optional override in `group_vars/all.yml` |
| `cm_manager_inventory_host` | `group_vars/all.yml` (default `cldr-mngr` host) |
| `cm_frontend_url_effective` | `resolve_caddy_service_public_urls.yml` — optional `cm_external_url` override only |
| `deployment_portal_public_host` | `resolve_caddy_service_public_urls.yml` — Caddy lab hostname for the deployment index (`portal.<ops-ip-dashed>.<base>`) |
| `pgadmin_caddy_public_url` | `resolve_caddy_service_public_urls.yml` — preferred browser URL for pgAdmin on Caddy port `deployment_portal_http_port` (default **81**) |
| `deployment_portal_ipa_modern_ui_available`, `deployment_portal_ipa_ui_path` | `build_deployment_portal_facts.yml` — SSH `stat` of `/usr/share/ipa/modern-ui/index.html`; selects modern UI only when installed, otherwise `/ipa/ui/` |
| `ipa_caddy_public_url`, `ipa_caddy_preferred_public_url`, `ipa_caddy_modern_public_url`, `ipa_caddy_legacy_public_url` | `resolve_caddy_service_public_urls.yml` — FreeIPA Caddy vhost base, installed/preferred UI, optional modern (`/ipa/modern-ui/`), and legacy (`/ipa/ui/`) browser URLs |
| `deployment_tier_b_url_checks` | `build_deployment_tier_b_url_checks.yml` on **localhost** — Tier B reads via `hostvars['localhost']` in `verify_service_urls_from_controller.yml` |
| `ecs_control_plane_url_effective` | `resolve_ecs_control_plane_url.yml` — `ecs_control_plane_url` or `https://<ecs_console_host_prefix>.<ecs_app_domain>` (default prefix `console-cdp`; no Caddy) |

**Consumers:** `25_verify_cm.yml` → `verify_cm_tiered_urls.yml`. Deployment portal playbooks do not gate portal success on CM: playbook **10** may render an inventory-only snapshot before CM exists, while **35** performs optional read-only live-stats queries. Portal stats try the controller-reachable CM address first, then keep discovery and all subsequent reads delegated to `cldr-mngr` when Jenkins cannot reach the CM API directly. A failed optional query renders unknown service/parcel values as `—`, never as measured zero. Prometheus healthy-target count is also captured from the ops host during refresh so the value is available on static/vhost portal origins.

**SSH target vs CM API target are separate facts — do not conflate them.** `ansible_control_reachability_effective` / `cm_connect_host` / `cm_api_client_host` only pick the address used for CM API `uri`/`wait_for` probes; they never change the real Ansible `ansible_host` used for SSH. Jenkins and external controllers use the public inventory generated from Terraform. `common_tasks/validate_ansible_ssh_reachability.yml` independently verifies those SSH targets. See `docs/OPERATIONS_GUIDE.md` "Running from any controller" and "Control-plane reachability".

---

## Editing checklist

1. Run `./jenkins/scripts/validate-ansible-contracts.sh` locally (needs `python3`).
2. If you add a `_portal_*`, `_acr_*`, or `deployment_portal_*` condition in `verify_*.yml`, ensure a setter exists (task `set_fact`, play vars, or `group_vars/all.yml`) and document it here.
3. Split `set_fact` tasks when one new key’s value references another key defined in the **same** task.
4. After logic changes, run `ansible-playbook --syntax-check` on affected numbered playbooks (Jenkins `ANSIBLE_SYNTAX`).

See also: `docs/OPERATIONS_GUIDE.md` (URL verification tiers), `docs/REFERENCE.md` (group_vars tables).

---

## Cluster domain / Ozone hostname (HDDS-16034)

| Fact / var | Set by | Notes |
|------------|--------|-------|
| `cluster_domain` | `group_vars/all.yml` | `ipaserver_domain` or `ad_domain` via `identity_provider_effective` |
| `cluster_domain_skip_ozone_hostname_validation` | `group_vars/all.yml` (default **`false`**) | Brownfield opt-out from `validate_cluster_domain_ozone_hostname.yml` |
| `_cluster_domain_ozone_validate` | `validate_cluster_domain_ozone_hostname.yml` | Ephemeral `command` result on **localhost** (`run_once`); not consumed downstream |

Import **`validate_cluster_domain_ozone_hostname.yml`** from **`detect_identity_provider.yml`** and playbook **02** before hostnames are applied.

---

## FreeIPA client enrollment (playbook 16)

| Fact | Set by | Notes |
|------|--------|-------|
| `ipa_kerberos_ccache_path` | `group_vars/all.yml` | Ansible **`KRB5CCNAME=FILE:…`** for **`ipa`/`kinit`** in automation — not **`default_ccache_name`** in krb5.conf |
| `ipa_httpd_disable_browser_krb_negotiate` | `group_vars/all.yml` (default **`true`**) | **`zz-ipa-disable-browser-krb.conf`** scopes `SetEnv gssapi-no-negotiate` to protected JSON/XML and Kerberos-session routes. Static `/ipa/modern-ui/` and `/ipa/ui/` remain public so password forms render; backend Kerberos remains enabled. |
| `ipa_server_packages_state`, `ipa_server_require_modern_ui` | `group_vars/all.yml` (defaults **`latest`**, **`false`**) | Play **12** refreshes package metadata and upgrades configured IPA with `ipa-server-upgrade` when packages change. The portal publishes the explicit Caddy `/ipa/modern-ui/` link; set the strict gate to `true` when the modern application must be enforced during installation. The direct `/ipa/ui/` URL remains documented for legacy-package fallback. |
| `krb5_libdefaults_default_ccache_commented_line` | `group_vars/all.yml` | Target commented KEYRING line on every enrolled host (`ensure_krb5_default_ccache_commented.yml`) |
| `krb5_kcm_default_ccache_path` | `group_vars/all.yml` | RHEL drop-in from which the active KCM `default_ccache_name` is removed, matching `cloudera.exe.prereq_kerberos` |
| `krb5_sssd_ccname_template` | `group_vars/all.yml` | SSSD login-session cache template (`FILE:/tmp/krb5cc_%U_XXXXXX`) on every enrolled host |
| `krb5_cm_managed_krb5_conf` | `group_vars/all.yml` (default **`true`**) | CM **`KRB_MANAGE_KRB5_CONF`** — CM regenerates **`/etc/krb5.conf`** on cluster hosts; set **`false`** to keep host/IPA-managed krb5 |
| `krb5_cm_libdefaults_safety_valve` | `group_vars/all.yml` | CM **`KRB_LIBDEFAULTS_SAFETY_VALVE`** when managed krb5 is on; defaults to **`krb5_libdefaults_default_ccache_commented_line`** (play **30**) |
| `krb5_conf_default_ccache_adjusted` | `ensure_krb5_default_ccache_commented.yml` | **`true`** when main krb5.conf, the KCM drop-in, or SSSD cache policy changed; gates **`ipactl`** / **SSSD** restart helpers |
| `ipa_client_preflight_enabled` | `group_vars/all.yml` (default **`false`**) | When **`true`**, `join_freeipa_client.yml` imports **`preflight_ipa_client_install.yml`** on hosts without **`/etc/ipa/default.conf`** (hostname **`hostname -f`**, FQDN **`getent ahostsv4`**, **`ipaserver`** **`getent hosts`**). No HTTPS **`/ipa/json`** probe — use RUNBOOK **`zlib.error`** **`curl`** checks on ipaserver misconfig. |
| `ipa_client_has_default_conf`, `ipa_client_has_partial_state`, `ipa_client_recovery_requires_uninstall` | `detect_ipa_client_install_state.yml` | Gates install and preflight; uninstall requires concrete client sysrestore markers |

**CM Kerberos rerun contract (play 30):** `cm_krb_credentials_current` means the principal/realm/KDC-specific marker exists and `kerberosInfo` confirms that same credential identity. `cm_krb_healthy_noop` additionally requires the CM Kerberos configuration to match. `kerberosInfo.kerberized=false` by itself is a normal pre-cluster state, not `/cm/config` drift, and must not trigger a redundant PUT or CM restart. CM returns `KRB_LIBDEFAULTS_SAFETY_VALVE` as `REDACTED`; item presence is therefore accepted on ordinary reruns, while `cm_krb_update_libdefaults_safety_valve=true` explicitly requests a rewrite. Configuration-only drift reports the exact differing non-secret values, performs one `/cm/config` reconciliation and CM restart while retaining confirmed credentials; it does not call `importAdminCredentials` or perform a second restart. A missing/stale marker, mismatched `kerberosInfo`, changed credential identity, or `cm_krb_force_credential_import=true` still runs the import and its required post-import restart. The wrapper keeps play 27 in its own process, then runs plays 28–30 together so their localhost facts reuse the stable post-Auto-TLS API endpoint; `prepare_cm_security_api.yml` dynamically includes endpoint discovery only when that shared URL is absent, avoiding hundreds of repeated skipped probe task lines. Each numbered playbook remains standalone.

**CM LDAP rerun contract (play 29):** CM can omit/redact values for both `LDAP_BIND_DN` and `LDAP_BIND_PW`. Their item presence proves the credential pair was configured; ordinary reruns do not compare unavailable values. Set `cm_ldap_update_bind_password=true` only for an intentional bind DN/password rotation. All non-secret LDAP settings remain value-compared and trigger one CM restart only on real drift. Post-restart API realignment dynamically includes full endpoint discovery only when the stored URL/version is invalid, so a healthy restart does not expand the entire skipped probe chain.

---

## PostgreSQL / CM database (standalone host)

| Fact | Set by | Notes |
|------|--------|-------|
| `postgres_inventory_group_resolved` | `group_vars/all.yml` | Auto: `[postgres]` → `[postgresql]` → `[db]` → `cldr-mngr`; pin with `postgres_inventory_group` |
| `postgres_inventory_host` | `group_vars/all.yml` | `groups[postgres_inventory_group_resolved][0]` — `ensure_cm_postgres_databases.yml` delegates all `psql` here (play **24** on `cldr-mngr`, play **29** on `localhost`) |
| `postgres_host_fqdn` | `group_vars/all.yml` | CM/CMS JDBC and Reports Manager probe host |
| `postgres_ensure_cm_db_psql_host` | `group_vars/all.yml` | Optional override (`""` = auto). When set via `-e`, used as `psql -h` on `postgres_inventory_host` (delegated; controller reachability irrelevant). |
| `postgres_ensure_cm_db_psql_host_effective` | `resolve_postgres_ensure_cm_db_psql_host.yml` (localhost) | Auto: `postgres_host_fqdn`, else DB host `private_ip`, else `ansible_host` — aligned with CM JDBC, not `127.0.0.1`. |
| `postgres_db_host_psql_cmd` | `ensure_cm_postgres_databases.yml` | `psql` path on `postgres_inventory_host` — from versioned `/usr/pgsql-<ver>/bin/psql`, `/usr/bin/psql`, or `which psql` after stat; Amazon Linux uses native `postgresql<cap>` (no PGDG); RHEL 8/9/10 uses PGDG + `postgresql<postgresql_version>`. |
| `_postgres_cm_db_tcp_probe_hosts` | `ensure_postgresql_running.yml` (localhost) | Ordered unique TCP probe list: effective host, `postgres_host_fqdn`, DB `private_ip`, `ansible_host`, then `127.0.0.1` as last resort. |
| `_postgres_cm_db_tcp_host_reachable` | `ensure_postgresql_running.yml` (localhost) | First probe host where `wait_for` reports `state: started`; may realign `postgres_ensure_cm_db_psql_host_effective` for delegated `psql`. |
| `_postgres_systemd_unit` | `ensure_postgresql_running.yml` | First matching systemd unit on `postgres_inventory_host` from `hostvars[...].os.postgres_service` (play **23**), `service_facts`, and `postgresql-<ver>` / `postgresql<ver>` / `postgresql` candidates from `postgres_db_host_psql_probe_versions`. Skips `systemd` when any `_postgres_cm_db_tcp_probe_hosts` entry accepts TCP (`wait_for` `state: started`, not task `failed`). Fails before the long wait when no unit is found. |

Optional inventory: add a dedicated group (e.g. `[postgresql]` with one host) and `cldr_hostname` in host vars; leave `postgres_inventory_group` empty for auto-detect, or set `postgres_inventory_group: postgresql` to pin.
