# ECS data services (CDW, CDE, CAI, Model Registry)

Playbook `34_setup_ecs_data_services.yml` enables Cloudera Data Services on an existing ECS private-cloud environment using **`cloudera.cloud`** (see `requirements.yml`, pinned commit reporting collection `3.3.0`) and the **CDP CLI** (`cdpcli` / `cdpy`).

The controller prerequisite task pins `cdpcli==0.9.166` from the configured
Python package index because that release exposes the private-cloud LDAP IAM
operations used by post-install automation and current private-cloud API
models. It installs the CLI in the dedicated
versioned virtual environment `ecs_cdp_cli_venv_path`, which defaults beneath
`ecs_persistent_state_dir` (`CDP_STATE_DIR` in Jenkins). This keeps the CLI in
the same writable `holautosa` state location as the credential cache instead of
deriving a path from workspace ownership. The task verifies that exact
executable before API changes, so an older or inconsistent system-wide `cdp`
cannot be selected. Cloudera Labs `cdpy` is pinned to Git tag `v2.1.0` with
`--no-deps` inside the same isolated virtual environment, avoiding similarly
named or stale packages in private indexes. Data-service module imports run
from an equivalent isolated runtime on the ECS master so `cloudera.cloud` can
always import `cdpy` and the REST client's `cryptography` signing dependency
where private control-plane DNS is resolvable. The controller runtime remains
available for standalone CLI and credential-bootstrap work.
Collection bootstrap also verifies that the effective
`cloudera.cloud.dw_cluster` module exposes the pinned commit's `private_cloud`
option. The former `v2.5.1` pin did not provide that option. If Jenkins has an
older collection that merely provides the module name, automation
force-installs the exact Git commit from `requirements.yml` instead of
accepting the incompatible copy.
The temporary ECS-master runtime exports both the legacy CLI profile variables
and the collection 3.3 REST-client variables (`CDP_CREDENTIALS_PATH` and
`CDP_ENDPOINT_URL`). Without the latter pair, CDW, CDE, and CAI module
operations exit before submitting requests because the new modules do not parse
`CDP_CONFIG_FILE` or `CDP_SHARED_CREDENTIALS_FILE`. Running these modules on
the external Jenkins controller is unsupported because private names such as
`console-cdp.apps.<cluster-domain>` resolve only inside the ECS network.
The ECS-master CDPy install uses the pinned GitHub tag archive over HTTPS rather
than a `git+` URL, so standalone ECS hosts do not require the `git` executable.

ECS installation owns authoritative DNS and initial CoreDNS reconciliation in
playbook 33 and its phased installer. Playbook 34 reconciles and verifies the
same DNS contract immediately before Data Services provisioning because a
later standalone rerun must not assume playbook 33 completed that boundary
successfully. After fresh-pod DNS verification, playbook 34 restarts and waits
for only `cdp/cdp-release-thunderhead-servicediscoverysimple` before loading
credentials or submitting CDW, CDE, or CAI operations.
For the same standalone guarantee, playbook 34 idempotently creates or verifies
the Base cluster `SDX` Data Context before DNS checks and service submission.
The context must expose HDFS, HIVE, ATLAS, and RANGER. This repeats the
playbook 31 completion gate without restarting or reconfiguring healthy Base
services, and prevents CDE from reaching chart installation without its remote
data context. Set `ecs_data_services_base_data_context_enabled: false` only
when an external process owns that preflight. This switch is independent of
playbook 31's `base_cluster_data_context_enabled`.

When Jenkins selects both `ECS_POST_INSTALL_TASKS` and `ECS_DATA_SERVICES`, LDAP
provider/admin IAM convergence runs only in post-install. The Data Services
stage does not repeat it. Data Services also no longer runs the Cloudera Manager
endpoint/client discovery chain because its `cloudera.cloud` modules communicate
with the ECS control plane through the isolated CDP CLI profile.

CDW, CDE, and CAI use the same `cloudera.cloud` request fields as the supplied
Cloudera Labs examples, adapted only for collection 3.3 option names. Matching
the supplied separate Labs playbooks, playbook 34 completes each selected
service before launching the next one: CDE and its default Virtual Cluster
first, then CDW and its catalog/Virtual Warehouses, then CAI and its TLS/UI
follow-up. CDE is intentionally completed before capacity-intensive CDW
warehouse provisioning so a constrained warehouse cannot prevent the CDE
service and Virtual Cluster from being created. The services are not launched
in parallel because they reserve capacity from the same ECS worker pool. CDW
and CAI submit with `wait: false` and use their structured `dw_cluster_info`
and `ml_info` APIs for bounded polling. Definitive submission errors fail
their service boundary immediately with the original module/API message. Only
documented ambiguous CDW responses
(`already exists`, `environment is already activated` with an existing cluster
id, HTTP 504, or timeout) proceed to structured discovery so the control plane
can prove whether the request landed. This avoids remote
`async_wrapper` output corruption and exposes live service failures directly.
CDE retains its existing bounded Ansible async wrapper on this integration
branch, but a completed async job that reports a module/API failure fails the
CDE boundary with that response before ingress or catalog registration. CAI adopts an existing healthy or in-progress workspace instead of calling
`createWorkspace` again. For TLS-enabled workspaces, automation derives the
stable endpoint from `ecs_cai_static_subdomain` and `ecs_app_domain`, creates
the namespace, and validates or converges `cml-tls-secret` **before**
submission. FreeIPA deployments issue the trusted base-host plus wildcard
certificate through the existing wildcard profile. AD, external-PKI, and
identity-provider-free deployments reuse a valid trusted secret or require
explicit controller-side certificate, key, and CA-bundle paths; automation
never creates a temporary/self-signed fallback. The secret must be
`kubernetes.io/tls`, the key must match, the certificate must be trusted,
unexpired for the configured minimum, and cover both the base endpoint and its
wildcard children. `createWorkspace` receives the same static subdomain and is
gated on successful secret validation. If a user-initiated deletion is still propagating, preflight waits
for the backend record and name reservation to disappear. A terminal failed
workspace is reported without deletion or recreation.

Fresh private CDE services request 40 CPU and 64 GiB by default with the
environment-specific scheduler parent `root.<environment>.cde`. The 40-CPU
default leaves capacity for a typical 22-CPU virtual cluster plus another
virtual cluster requiring the 12-CPU minimum. Override
`ecs_cde_cpu_requests` when a different fresh-service capacity is required;
the collection API does not resize an existing private-cloud service quota.
CDE Virtual Cluster candidate names are preserved exactly when they fit within
the service API limit of 30 characters. Trimming is applied only when the stable
name or a numbered fallback would exceed that limit. For the standard
`<deployment-prefix>-ecs-cluster-de-vc` shape, an overlength name abbreviates
the deployment prefix from the right while preserving its recognizable
beginning and the stable service suffix. For
example, `autodeploytest-ecs-cluster-de-vc` becomes
`autodepl-ecs-cluster-de-vc`, not `todeploytest-ecs-cluster-de-vc`.
Before a rerun, CDE uses the signed `de list-services` summary, which does not
contact Cloudera Manager, to identify an existing terminal `*Failed` service.
Automation reports that service and fails only the CDE boundary; it does not
disable, delete, or recreate it. CDW and CAI apply the same non-destructive
terminal-failure policy. Healthy and in-progress resources remain eligible for
normal module adoption, and a user-initiated CAI deletion is allowed to finish
before a new workspace is submitted. Automation does not restart IAM/Liftie
deployments or delete control-plane datastore state.
Model Registry obtains Ozone S3
credentials from `ecs_model_registry_sdx_group` (default `sdx`) when that
optional override group has hosts; otherwise it automatically uses the first
host in `base_cluster_master_group`, where the standard base-cluster template
places the Ozone manager, SCM, and S3 Gateway roles. A missing Ozone-capable
inventory host is reported immediately but deferred to the final aggregate
assertion so CAI readiness and CDW follow-up diagnostics still run.
The automation machine-user key signs the request, but CRP namespace ownership
requires a human IAM user CRN. Model Registry therefore passes
`ecs_model_registry_creator_crn`, or the LDAP admin user CRN resolved earlier
in the same run, as `--creator-crn`; machine-user CRNs are rejected before
submission.
Each CDW, CDE, and CAI attempt has an independent failure boundary. A failed
service is recorded without preventing the next selected service from running,
and the final aggregate assertion fails only after all selected services and
successful-service follow-up work have been attempted. Model Registry remains
sequential because it has separate Ozone and environment prerequisites.
`ecs_data_services_status_wait_retries` and
`ecs_data_services_status_wait_delay` bound structured CDW/CAI polling.
`ecs_data_services_module_wait_timeout` remains the bound for cleanup calls
that use module-owned waits. The async settings remain only for CDE on this
integration branch. Failed CDW provisioning also collects pod status,
`hue-query-processor-0` description, and recent container logs from
`warehouse-<environment>` on the ECS master.

## Prerequisites

| Step | Playbook / action |
|------|-------------------|
| ECS experience cluster + control plane | `33_setup_ecs_cluster.yml` |
| Wildcard DNS `*.apps.<domain>` → ECS master | `19_setup_wildcard.yml` (FreeIPA) |
| Automation API access key | `ecs_auto_provision_api_access_key` + bootstrap key, or `ecs_api_*` |
| Deployment portal Caddy (optional ingress) | `10_setup_deployment_portal.yml` |

## Enable in Jenkins / group_vars

**Per-service flags** (recommended):

| Ansible | Jenkins parameter | Installs |
|---------|-------------------|----------|
| `ecs_deploy_cdw: true` | `ECS_DEPLOY_CDW` | CDW + Hive/Impala VWs |
| `ecs_deploy_cde: true` | `ECS_DEPLOY_CDE` | CDE |
| `ecs_deploy_cai: true` | `ECS_DEPLOY_CAI` | CAI (ML workspace) |
| `ecs_deploy_cai_registry: true` | `ECS_DEPLOY_CAI_REGISTRY` | Model Registry (uses `[sdx]` when populated, otherwise first base master) |

Turn on **`ecs_data_services_deploy_enabled`** (or **`ECS_DATA_SERVICES_DEPLOY_ENABLED`**) for the phase, or set any **`ECS_DEPLOY_*`** flag — playbook 34 runs when at least one service is selected.

On a healthy ECS control plane, automation reads the installer-generated signed
credential from Kubernetes secret `cdp/cm.creds`, field `cdp_keys.json`, and
uses it only to bootstrap the dedicated automation machine user. Secret values
are protected with Ansible `no_log`.

If that installer secret is unavailable, create one administrator access key in
Management Console and store it in Jenkins as a **Username with password**
credential:

- username: access-key ID
- password: private key

Set `ECS_IAM_BOOTSTRAP_CREDENTIAL_ID` to that fallback Jenkins credential ID.
Playbook 34 uses the installer or fallback key only to create
`cldr-automation-sa`, grants that machine user tenant
and effective-environment resource roles, creates its V2 access key, and caches
the generated credential with mode `0600`. Signed bootstrap CDP CLI calls and
their temporary profile run on the ECS master so private Management Console DNS
and ingress remain reachable from an external Jenkins controller; only the
resulting automation credential cache is written on the controller. Subsequent
runs use the automation key and do not require the administrator key. Running playbook 34 with
`ECS_DATA_SERVICES_DEPLOY_ENABLED=true` and no service selected performs only
this IAM bootstrap.

CDP CLI TLS verification follows `ecs_control_plane_validate_certs`. The default
`false` supports the installer-managed private console certificate. For strict
verification, set it to `true` and set `ecs_control_plane_ca_bundle` to a CA
bundle path available on the ECS master. Raw signed Data Services calls,
including CDE service discovery and Model Registry list/create, use the same
isolated CLI prefix and TLS policy: a configured CA bundle takes precedence,
strict validation without a bundle uses the system trust store, and the
default non-strict mode passes `--no-verify-tls`.

The preferred environment name is the first IPA/domain label. If the healthy
control plane already contains exactly one environment (for example the
vendor-created `apps` environment), automation adopts it. If no environment
exists, automation creates the preferred private-cloud environment using the
configured CM cluster and credentials.

Machine-user and LDAP-admin IAM convergence reads existing tenant and
environment resource-role assignments first. Reruns invoke assignment APIs only
for missing roles, so already-converged users remain `ok` rather than producing
misleading `changed` results.

LDAP provider mutations and LDAP-admin IAM assignments run through an isolated
CDP CLI on the ECS master. This keeps the standalone playbook functional when
the Ansible controller or Jenkins cannot resolve or route to the private
`console-cdp` hostname. The FreeIPA CA is supplied to the IAM API as a protected
PEM certificate value, as required by the CLI array schema rather than as a
controller or remote file URI. Temporary profiles and automation credentials
are removed from the ECS master after the post-install block.

Generated machine-user credentials appear in the portal's authenticated
**Operator access** panel and remain in the controller cache with mode `0600`.
The portal entry identifies the machine user and environment and maps the
displayed username/password fields to `cdp_access_key_id`/`cdp_private_key`.
They are not attached to Jenkins email. Data-service URLs are persisted to the
catalog cache, restored during portal refresh, and included in the normal
portal/access-URL email report.

The controller cache location is selected automatically:

- Jenkins: `$CDP_STATE_DIR`, set by `jenkins/scripts/run-ansible.sh` beneath
  `$CREDENTIALS_HOME` or the passwd home of `CREDENTIALS_USER` (default
  `holautosa`), outside the Git checkout. The scripts verify this directory is
  writable before use. This prevents `CleanBeforeCheckout` from deleting
  credentials and creating another access key on every rerun.
- Standalone runs: `$CDP_STATE_DIR` when explicitly set, otherwise
  `$XDG_STATE_HOME/cdp-onprem-automation/`, or
  `$HOME/.local/state/cdp-onprem-automation/` when `XDG_STATE_HOME` is unset.

Set `CDP_STATE_DIR` or override `ecs_persistent_state_dir` when another
persistent location is required. `CDP_ARTIFACTS_DIR` remains the location for
non-secret per-build logs and reports. The playbook reports the state path when
it creates or reuses the credential cache and does not generate a replacement
key while valid cached credentials are available.

Before LDAP/IAM mutations, automation validates the cached credential with a
signed, read-only private IAM `list-users` request. (`get-access-key` remains
in the pinned CLI but is removed by the private IAM server.) If IAM
explicitly reports that the key is missing,
unauthenticated, or invalid, automation removes only that stale cache, creates
a replacement key through the configured installer/bootstrap credential, and
rebuilds the isolated ECS-master profile. Network and unrelated API errors
remain fatal and do not trigger credential rotation.

Credential values are serialized with JSON-compatible YAML quoting so
multiline private keys remain intact. An unreadable legacy cache no longer
blocks deployment portal refresh. ECS post-install/Data Services automation
ignores an invalid cache and creates a replacement key only when no valid
explicit or cached credentials remain.

For ECS console revalidation, machine-user credentials, IAM/LDAP permissions,
and portal credential synchronization without reinstalling ECS, run:

```bash
DEPLOY_PHASE=8 ./pvc_setup.sh
```

The underlying standalone playbook is
`34_setup_ecs_post_install.yml`; the wrapper then runs
`35_sync_deployment_portal_access.yml`. The latter updates only
`operator-credentials.json` and the protected operator-access HTML fragment in
the existing portal. It does not run Docker Compose, pull images, recreate
Caddy or pgAdmin, or modify monitoring.

**List form** (unioned with flags):

```yaml
ecs_data_services_deploy_enabled: true
ecs_data_services_install: [cdw, cde, cai]  # model_registry for registry only
```

`model_registry` uses an Ozone-capable host for S3 credentials (Kerberos
`admin` / `common_password`). It prefers the optional **`[sdx]`** inventory
group when populated and otherwise selects the first host from
`base_cluster_master_group`.

## API endpoint

Signed API calls and the management console UI use **`https://<ecs_console_host_prefix>.<ecs_app_domain>`** (default **`console-cdp`**; `ecs_control_plane_url_effective` / `ecs_cdp_console_api_url_effective`). Override with `ecs_control_plane_url` or `ecs_cdp_console_api_url` when needed.

Generated CDP CLI profiles set `cdp_endpoint_url` to that console root and
set the legacy/Altus `endpoint_url` to the same root plus `/api/v1`. The latter
is required for private-cloud IAM commands; without it, CDP CLI falls back to
the public `iamapi.us-west-1.altus.cloudera.com` endpoint.

## Optional ECS LDAP and admin user

| Variable | Jenkins | Purpose |
|----------|---------|---------|
| `ecs_ldap_provider` | (group_vars) | `auto` (default), `freeipa`, `ad`, `external`, or `none`; `auto` follows the active Ranger/identity directory provider |
| `ecs_ldap_enabled` | `ECS_LDAP_ENABLED` | Sync the selected LDAP provider to ECS (`cm-ldap`) via `cdp iam`; defaults true |
| `ecs_data_services_configure_ldap` | (group_vars) | Also sync LDAP when installing CDW/CDE/CAI in playbook 34 |
| `ecs_ldap_admin_user_enabled` | `ECS_LDAP_ADMIN_USER_ENABLED` | Defaults true. Create FreeIPA user **`{{ ecs_ldap_admin_user_prefix }}admin`** (default `cldradmin`), or reconcile that pre-existing AD/external LDAP user into ECS IAM |
| `ecs_ldap_admin_user_prefix` | (group_vars) | Prefix before `admin` in the username |
| `ecs_ldap_admin_email` | (group_vars) | IAM display/lookup email for the LDAP admin; defaults to `<username>@<cluster domain>` |
| `ecs_ldap_admin_password` | (group_vars) | FreeIPA password (default `common_password`) |
| `ecs_ldap_admin_group` | (group_vars) | LDAP group used for Data Services administration; defaults to `{{ ecs_ldap_admin_user_prefix }}admins`. FreeIPA deployments create it and add the LDAP admin user |
| `ecs_ldap_external_*_attribute` | (group_vars) | External LDAP email/first-name/last-name mappings; defaults `mail`, `givenName`, `sn` |

LDAP admin IAM ensures the LDAP provider is the default identity provider,
creates or resolves the matching control-plane user record, and assigns roles
using its stable user CRN rather than the LDAP login name. Defaults select
administrative tenant and environment roles using
`ecs_ldap_admin_tenant_role_name_regex` and
`ecs_ldap_admin_resource_role_name_regex`; this excludes machine-user-only
tenant roles. Set `ecs_ldap_admin_assign_all_tenant_roles` or
`ecs_ldap_admin_assign_all_resource_roles_on_env` only when the target control
plane explicitly supports every returned role for human users.

FreeIPA deployments create `cldradmin` and its `cldradmins` Data Services
administrator group idempotently. AD and external LDAP deployments do not
mutate the external directory: create the configured `ecs_ldap_admin_username`,
`ecs_ldap_admin_email`, and `ecs_ldap_admin_group` there first, or explicitly
disable `ECS_LDAP_ADMIN_USER_ENABLED`.

The private control plane requires `identityProviderCrn` when creating an LDAP
user record. Automation creates a temporary per-run IAM model override that
idempotently ensures this field is present, invokes `create-user` with
`--identity-provider-crn`, and removes the override with the temporary profile.
It also preflights every CDP CLI operation used by LDAP/IAM post-install before
performing mutations.

Runs at the end of **`33_setup_ecs_cluster.yml`** when `ecs_ldap_*` is enabled, and in **`34_setup_ecs_data_services.yml`** (LDAP-only is allowed without CDW/CDE/CAI).

## Caddy ingress

Service UIs are proxied from the **deployment portal** host to the ECS master HTTPS ingress (`deployment_portal_Caddyfile_ecs_data_services.inc.j2`). Hostnames follow `*.{{ ecs_app_domain }}` (CDE/CAI service ids, `hue-<vw>.<ecs_app_domain>` for CDW).

Re-run `35_refresh_deployment_portal.yml` after changing catalog URLs if you skip the Caddy play in `34`.

The service lifecycle follows the Cloudera Labs patterns in
`cloudera-ce-aws-template` and `cloudera.exe`: each selected service is
completed before the next service starts. CDW and CAI submit with `wait: false`
and are observed through `dw_cluster_info` and `ml_info`; CDE retains the
integration branch's bounded async module job. Structured polling avoids remote
Ansible async-wrapper parsing failures for CDW/CAI and supports adoption of
existing resources. One service failure is retained for the final aggregate
report without preventing later selected services from running.

For CAI, playbook 34 first converges the trusted TLS secret for
`<ecs_cai_static_subdomain>.<ecs_app_domain>` and its wildcard children, then
submits `createWorkspace` with that same static subdomain. A valid existing
secret is reused without rotation. Invalid or temporary material is replaced
only through FreeIPA or explicitly configured external PKI inputs. Missing
trusted material fails before submission. After submission or adoption,
`ml_info` must return the same endpoint hostname before ListenerSet, terminal
status, and UI verification continue. An adopted endpoint mismatch fails
without changing the secret or recreating the workspace.
The final probe accepts successful,
redirect, authentication-required, or forbidden responses. A persistent
ingress-default 404 fails the final aggregate check and prints the `cml`
namespace pods, services, ingresses, ingress description, and recent events.
Tune the bounded wait with `ecs_cai_ui_wait_retries` and
`ecs_cai_ui_wait_delay`; disable certificate automation with
`ecs_cai_configure_wildcard_tls: false` only when an external process manages
the namespace secret.

## Variables

See `group_vars/all.yml` (`ecs_cdw_*`, `ecs_cde_*`, `ecs_cai_*`, `ecs_model_registry_*`, `ecs_cdp_environment_name`).

Use a unique `ecs_cdp_environment_name` for each fresh Base/ECS deployment.
`ecs_cdp_environment_adopt_single_existing` defaults to `false`, so a requested
new environment cannot silently adopt a differently named existing environment
whose SDX cluster binding may belong to an older Base cluster.

Remote-context retrieval is performed by the long-lived
`cdp-release-thunderhead-servicediscoverysimple` JVM. A stale negative DNS
cache in that process can produce `UnknownHostException` for the CM FQDN even
when CoreDNS and fresh pods resolve it correctly. Playbook 34 restarts and
waits for only that deployment after pod-based DNS verification and before any
Data Services credentials or submissions. Disable this only for diagnostic
isolation with `ecs_data_services_refresh_service_discovery_dns: false`.
Do not restart CoreDNS, CDW, CDE, or CAI or alter principals/keytabs for this
symptom.

`ecs_coredns_forwarders` optionally overrides the direct DNS candidate list.
When empty, FreeIPA tries the first `ipaserver` private and Ansible addresses,
while AD uses `ad_dns_servers`. Every candidate must prove all required A
answers before use. `ecs_coredns_upstream_probe_retries` and
`ecs_coredns_upstream_probe_delay` bound that validation.
`ecs_coredns_allow_node_resolver_fallback` controls whether non-loopback
nameservers from the ECS master's `/etc/resolv.conf` may be considered after
all inventory-derived direct candidates fail; fallback is not used when
`ecs_coredns_forwarders` is explicitly set. Every fallback candidate must pass
the identical A-record checks.

Terminal failed CDE services are reported from `de list-services` without
calling disable or delete. The CDE rescue boundary records the diagnostics,
later selected services still run, and the final aggregate assertion reports
the failure.

Before launching CDW, the playbook queries the control plane. Running and
in-progress clusters are adopted and monitored through `dw_cluster_info`
instead of calling `createPrivateCluster` again. Terminal `Error` or `Failed`
clusters are reported without deletion or recreation. An existing cluster
whose status is exactly `Deactivated` (case-insensitive) fails preflight before
FreeIPA principal mutation or submission. The pinned `cloudera.cloud`
`dw_cluster` module does not reconcile or reactivate that state. Fresh
activation defaults `ecs_cdw_low_resource_mode: true` and uses the repository
`cdw_private_dwx` module to reproduce the exact DWX v2 UI request:
`clusterName`, `validationOnly: false`, an empty custom subdomain,
`enableLowResourceMode: true`, and an empty proxy bootstrap object. The module
derives the account from the environment CRN, opens an ephemeral local-console
session, and does not persist its cookie.
Existing clusters are reused as-is because Low Resource Mode is a
creation-time setting; deactivate/delete an old standard-resource cluster
before rerunning if it must be replaced. Automation does not silently delete,
recreate, or restart the control plane.
`Deactivated` is also a terminal structured polling status, while only
`Running` is accepted as success. For FreeIPA, the playbook idempotently
ensures that the required `host/<hostname>` and `hive/<hostname>` principal
objects exist because CM `/cm/retrieveKeytab` requires pre-existing
principals. Automation creates only the synthetic FreeIPA host container.
CM's supported `generateCredentialsAdhoc` command creates the missing Hive
service principal and its initial key together. Automation waits for that
command and verifies that FreeIPA reports the Hive service as keyed. It never
runs `ipa-getkeytab` or handles keytab bytes. Existing keyed services are left
unchanged.

Before that control-plane query, CDW performs a read-only Base readiness gate.
CM `kerberosInfo` must report `kerberized=true` with the configured realm and
KDC host, and the Base-cluster HDFS service must report
`hadoop_security_authentication=kerberos`. This prevents a standalone
playbook-34 run from submitting CDW against an incomplete Base/CM Kerberos
setup. It does not treat CM metadata as proof of the later DWX principal
handoff; failure diagnostics still inspect that separate boundary.

The product-standard private-cloud CDW hostname is
`dwx-env-<environment>.cdp.local`, even when the deployment DNS domain and
Kerberos realm are different (for example, `cldr.internal.arpa` and
`CLDR.INTERNAL.ARPA`). Automation ensures the FreeIPA host object, then
inspects the Hive service. If the service is absent, it supplies that service
principal to CM `generateCredentialsAdhoc`; CM creates the service and key.
CM `/cm/retrieveKeytab` and CDW own retrieval and subsequent rotation.
Pre-created keyless Hive services are rejected because CM skips their
generation and then fails `merge_credentials.sh` with no component keytabs.
While CDW is deactivated, remove only the confirmed keyless Hive service,
preserve the host object, and rerun so CM can create it correctly.

If CM still retains a credential for an already removed Hive service,
`generateCredentialsAdhoc` completes with `No roles required Kerberos
credentials to be generated`. For this damaged state only, set
`ecs_cdw_repair_stale_cm_credentials=true` and
`ecs_cdw_repair_stale_cm_credentials_confirm=<environment-name>`. The exact
confirmation gates CM `deleteCredentials?deleteCredentialsMode=unused`;
automation never requests deletion mode `all`. Remove both recovery values
after the successful run.

CDW workload containers may inherit a `KCM:` default credential cache even
though the Kubernetes nodes do not run a KCM daemon. After the Database
Catalog record appears, automation reads its supported CDW service
configuration with `dw describe-dbc-config`. It calls additive
`dw update-dbc --config` only when the `env` config block does not already set
`KRB5CCNAME=FILE:/tmp/krb5cc_metastore`. The supported schema places this block
under `applicationConfigs.metastore`; automation merges the value into the
live metastore `env` block and preserves existing keys such as `SERVICE_OPTS`.
The update request contains only that metastore `env` block rather than
re-submitting generated read-only configuration returned by
`describe-dbc-config`.
When the persisted configuration is
already correct but the generated metastore pod still lacks the variable,
automation calls supported `dw start-dbc --force-refresh` and verifies the
recreated pod before continuing. The CDW control plane therefore owns
the generated metastore workload configuration, and healthy reruns are
no-ops. This prevents `kinit: No KCM server found while getting default
ccache` without changing the metastore PVC, database, service, or principal.
During a fresh activation, the private `create-private-cluster` API has no
Database Catalog service-config field. The control plane can therefore create
the first metastore pod before the separate configuration API accepts updates.
As soon as a new catalog is observed in any nonterminal transitional status
while its generated metastore pod lacks the FILE cache, automation keeps the
generated StatefulSet on the FILE cache and recreates only a stale
`metastore-0`. While the fresh catalog rejects `update-dbc`, each bounded retry
rechecks the persisted configuration and restores the StatefulSet if the CDW
operator regenerated it with KCM. A pod whose current or previous logs still
report KCM is also recreated even when its visible environment already says
FILE. Including `Updating` recovers the case where the API setting was already
persisted but the stale pod still blocks the transition.
After the control plane accepts and persists the value, a fresh catalog
continues its natural `Accepted`/`Starting` activation without a
`start-dbc --force-refresh` request. Force-refresh is reserved for established
stale or intentionally stopped catalogs. A successful `update-dbc` can become
visible through `describe-dbc-config` asynchronously, so automation polls
until the metastore application `env/KRB5CCNAME` value is exposed before its final assertion.
Automation verifies the generated pod without modifying any other workload,
principal, database, or PVC.
If another DWX operation temporarily owns the Database Catalog lease or the
catalog is transitioning through `Starting`, `Stopping`, or `Updating`,
automation retries both the supported configuration update and force-refresh
start within the same bounded ten-minute refresh window rather than treating
the transient state, `already leased by operation`, or
`another operation ... is already in progress` as a terminal failure.
`start-dbc --force-refresh` also waits while the immediately preceding
configuration update still reports the catalog as `Updating`. A catalog
intentionally deactivated in the UI therefore returns from `Stopped` through
the supported start path even when its persisted configuration and existing
pod template are already converged.

Automation never removes a CDW principal automatically. The DW control-plane
cluster query can return no records even while the backend still considers the
environment activated, so absence from that query is not sufficient proof that
deleting a principal is safe. Environments touched by an older automation
version must retain their current principal state for diagnostics and use a
supported DWX recovery workflow rather than an inferred cleanup.

After the default database catalog reaches `Running`, automation inspects and
retains existing selected Virtual Warehouses and creates only missing
services. `ecs_cdw_virtual_warehouse_types` defaults to `[hive]`; Impala and
Trino are explicit opt-ins so a user-deleted optional warehouse is not
silently recreated on the next run. Selected warehouses use the smallest
`xsmall` template and the private-cloud CDW resource pool
`root.<environment>.cdw`. The resource pool is passed explicitly because the
private-cloud API rejects an inherited parent pool that is not the catalog's
pool or one of its children. Warehouses are converged sequentially in Hive,
Impala, then Trino order; each must become `Running`, `Stopped`, or `Suspended`
before the next is submitted. This prevents simultaneous create requests from
competing for the same initial capacity, while treating an autosuspended
warehouse as healthy on reruns. Existing warehouses are never deleted or
recreated by this reconciliation. Impala creation also uses the configurable
`ecs_cdw_impala_options`, `ecs_cdw_impala_ha_settings`,
`ecs_cdw_impala_autoscaling`, and `ecs_cdw_impala_additional_quota` values.
Their defaults match the minimum private-cloud UI selection: HA disabled,
coordinator shutdown disabled, autosuspend after 300 seconds, executor groups
1–5, scale-out delay 20 seconds, scale-in delay 300 seconds, and zero
additional quota. Query logging is left to the private control plane because
The pinned CDP CLI marks both `--impala-query-log` and `--no-impala-query-log` as
public-form-factor-only arguments. The CLI also does not expose the UI's named
resource-template selector on `create-vw`; `ecs_cdw_vw_tshirt_size: xsmall`
is the supported minimum-size input. For reduced-resource Hive creation,
automation uses the exact private DWX v2 UI endpoint because signed v1
`createVw` accepts but does not apply `resourceTemplate`. It opens a
short-lived local-console session from configured credentials, submits the
captured UI payload (`xsmall`, `hive-low`, resource pool, image version,
autoscaling, query isolation, and SSO/HA flags) to the CDW cluster-ID route,
and protects both login and
cookie-bearing requests with `no_log`. No browser cookie or session token is
read from Jenkins, files, or operator input. Trino creation accepts
`ecs_cdw_trino_autoscaling` and
`ecs_cdw_trino_additional_quota`. The autoscaling map defaults to empty so CDW
retains the xsmall UI defaults, including its two initial executors; optional
supported keys are `trinoDisableAutoScaling`, `trinoMinWorkerCount`,
`trinoMaxWorkerCount`, `trinoShutdownGracePeriod`,
`trinoScaleUpDelaySeconds`, and `trinoScaleDownDelaySeconds`.

Before waiting for warehouses to become healthy, new warehouses receive the
common `env` config block during `dw create-vw`. Automation then reads the live
service configuration and uses the pinned CLI's supported
`dw update-vw --config` operation to merge
`KRB5CCNAME=FILE:/tmp/krb5cc_cdw` without dropping existing environment
values. Hive also receives explicit HiveServer2, query-coordinator, and
query-executor application blocks because private CDW does not consistently
propagate the common block into generated Hive pods. Automation verifies the
HiveServer2 and executor pod environments before waiting for health; it does
not patch generated Kubernetes controllers directly.

If the database catalog API remains non-`Running` after the bounded wait,
automation performs one read-only health check of the exact
`warehouse-<environment>` namespace. It may continue only when the API still
returns a catalog record, both `metastore` and `hue-query-processor` workloads
are present, and every non-Job pod is Running with all declared containers
Ready. This handles stale control-plane status without treating a merely
existing namespace as success and without patching or restarting generated
workloads. Disable this narrow fallback with
`ecs_cdw_catalog_kubernetes_health_fallback: false`.

Failure diagnostics describe all Pending warehouse pods and include namespace
events, PVC state, and node allocatable CPU/memory and taints. A metastore pod
waiting for scheduling therefore reports the exact `FailedScheduling` reason
without mutating or deleting CDW-owned Kubernetes resources.

For a confirmed disposable failed activation, playbook 34 supports an
explicit CDW-only force reset when `ecs_cdw_force_reset_cluster_id` and
`ecs_cdw_force_reset_confirm` contain the same exact cluster ID. The task
reuses the temporary signed profile, calls the supported DW delete operation,
waits for that ID to disappear, and then continues activation. The reset does
not affect ECS, Base, CDE, CAI, or FreeIPA, but it destroys CDW objects attached
to the named cluster. Before cluster deletion, the reset enumerates and removes
Hive and Iceberg federation connectors used by Trino because those dependencies
otherwise prevent Trino deletion and CDW deactivation. The reset first
describes the exact cluster and skips deletion unless its status is terminal
`Error` or `Failed`, preventing stale recovery values from deleting healthy or
progressing CDW resources or aborting an ordinary rerun. Clear both reset
variables after the one recovery run. An already-absent `404 NOT_FOUND` result
is idempotent. If `createPrivateCluster` still reports the same hidden cluster
ID, the remaining binding is internal DWX datastore state for which the
published CLI exposes no reset operation.

A gateway timeout from `createPrivateCluster` is treated as ambiguous:
automation continues structured discovery and accepts the recovered cluster
when the backend received the request. An already-exists response follows the
same adoption path.

When CDW activation fails, the failure diagnostics are intentionally
non-mutating. They describe the ECS environment, read CM `kerberosInfo`, verify
the base cluster HDFS authentication mode, inspect the expected FreeIPA host
and Hive service principals, collect recent CM Kerberos errors, and list
matching warehouse namespaces. The summary classifies the first observable
failure boundary as environment binding, CM/base-cluster Kerberos, FreeIPA
administrator/KDC access, DWX-to-CM/KDC principal creation, or the subsequent
principal/keytab handoff. These checks never create, retrieve, rotate, or
delete a principal or keytab.

`ecs_data_services_module_wait_timeout` bounds cleanup calls that retain
module-owned waits. `ecs_data_services_status_wait_retries` and
`ecs_data_services_status_wait_delay` bound CDW/CAI lifecycle polling. The
`ecs_data_services_async_*` values apply only to CDE on this branch.

CAI external-PKI variables are standalone Ansible controller paths:
`ecs_cai_tls_certificate_path`, `ecs_cai_tls_private_key_path`, and
`ecs_cai_tls_ca_bundle_path`. `ecs_cai_static_subdomain` defaults to `cai` and
must remain a valid DNS label of at most 15 characters;
`ecs_cai_tls_minimum_validity_seconds` defaults to one day.
AD and deployments without an in-inventory FreeIPA server must configure the
CA bundle even when reusing a pre-existing secret so trust can be verified.

## Not automated (Labs reference gaps)

- FreeIPA wildcard TLS for CDE-specific domains; CAI `cml-tls-secret` is automated.
- Prometheus ingress patches on ECS masters (reference `ecs_masters` plays).
- CDE environment-role permissions for end users.
