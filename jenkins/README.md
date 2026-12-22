# Jenkins Pipeline — CDP On-Prem Automation

Declarative pipeline with **checkbox stage selection**, standard prerequisite validation, and **REFRESH_JENKINSFILE** support.

## Table of contents

- [Pipeline variants](#cloudera-ce-aws-pipeline)
- [Required plugins](#required-jenkins-plugins)
- [Console output](#console-output-colored-ansible-by-default)
- [Reloading Jenkinsfile parameters](#reload-parameters-after-jenkinsfile-changes)
- [Default parameters](#default-parameter-values)
- [Stage checkboxes and copy-ready combinations](#stage-checkboxes-pipeline_stages)
- [Validation checks](#validation-checks)
- [Input validation](#input-validation-groovy--before-checkout)
- [Terraform overrides](#terraform-ui-overrides)
- [Ansible group_vars override](#ansible-group_vars-override-ansible_group_vars_yaml)
- [Credentials](#license-and-cm-archive-credentials)
- [Artifacts](#artifacts)
- [Troubleshooting](#troubleshooting)
- [Local testing](#local-testing)

## cloudera-ce-aws pipeline

`Jenkinsfile.ce-aws` defines a separate job that keeps
[`cloudera-labs/cloudera-ce-aws`](https://github.com/cloudera-labs/cloudera-ce-aws)
as the deployment implementation. It checks out the selected upstream ref into
`.ce-aws`, generates the mandatory upstream configuration, and runs its
playbooks unchanged with `ansible-navigator`.

The job accepts `JENKINS_IP` as one exact IPv4 address and generates one
`ingress_cidr` entry with a `/32` suffix. Do not enter a network or CIDR in that
field. Optional `PORTAL_ADDON` and `MONITORING_ADDON` stages copy this
repository's Ansible add-on code into the upstream project-local `.local`
directory, adapt upstream inventory group names, and deploy the portal and
monitoring stack on the upstream `reverse_proxy` host. The add-on Caddy listener
uses port `81`; upstream HTTPS on port `443` remains owned by cloudera-ce-aws.
The pipeline injects `jenkins/ce-aws/portal-ingress.tf` into the upstream
Terraform working directory. That state-managed rule opens only TCP `81` on
the upstream reverse-proxy security group and reuses the upstream managed
prefix list containing the single Jenkins `/32`.

Create a second Jenkins Pipeline job whose **Script Path** is
`Jenkinsfile.ce-aws`. Required inputs are `NAME_PREFIX`, `AWS_REGION`,
`COMMON_PASSWORD`, `OWNER_EMAIL`, and `JENKINS_IP`. The agent must provide
working AWS credentials and `ansible-navigator`. Upstream Terraform state stays
under `.ce-aws/tf_cluster_aws`; generated files containing passwords are removed
after every build.

Use `CE_AWS_CONFIG_OVERRIDES_YAML` for upstream options from
`config-template.yml`; dedicated Jenkins fields (`NAME_PREFIX`, `AWS_REGION`,
`COMMON_PASSWORD`, `OWNER_EMAIL`, and the generated Jenkins-IP `/32`) take
precedence. Use `ADDON_OVERRIDES_YAML` when an upstream per-service password
differs from `COMMON_PASSWORD`, so portal credentials and monitoring
configuration match the deployed service.

## Required Jenkins plugins

| Plugin | Purpose |
|---|---|
| Pipeline | Declarative pipeline |
| [Extended Choice Parameter](https://plugins.jenkins.io/extended-choice-parameter/) | `PIPELINE_STAGES` checkboxes |
| [Email Extension](https://plugins.jenkins.io/email-ext/) | Success/failure notifications |
| [AnsiColor](https://plugins.jenkins.io/ansi-color/) | Colored Ansible console (default) |

## Console output (colored Ansible by default)

### Operator guide: local terminal vs Jenkins

| | **Local** (`./pvc_setup.sh`, wrappers on your laptop) | **Jenkins** |
|---|---|---|
| **Colors** | Full ANSI when stdout is a TTY (`ui.sh`, Ansible default callback) | Colored Ansible + phase headers via AnsiColor (`options.ansiColor`) |
| **Phase / playbook framing** | Colored `PHASE:` / `PLAYBOOK:` lines with Unicode or ASCII rules | Colored `PHASE:` / `PLAYBOOK:` headers |
| **Ansible task output** | Standard Ansible stdout (per-host) | Default Ansible callback with classic per-host `ok` / `changed` lines |
| **Artifact logs** | Whatever you tee locally | Plain ASCII (ANSI stripped); console keeps color |

Jenkins uses full colored console output with per-host Ansible lines. The former console-format controls are internal defaults and are no longer shown on **Build with Parameters**.

**Do not** set `JENKINS_PLAIN_LOG=0` without AnsiColor and `JENKINS_ANSI_CONSOLE=1` — you may get raw escape sequences in the Blue Ocean / console log.

Self-tests: `jenkins/scripts/test-jenkins-ansi-pipe.sh`, `jenkins/scripts/test-jenkins-plain-callback.sh`.

---

Jenkins agents often show **raw ANSI** (`[1;33mPHASE:…`) when stdout is piped through `tee` without a working AnsiColor wrapper. The pipeline defaults to **colored Ansible on the console** (AnsiColor + default stdout callback). **Artifact logs** (`jenkins/artifacts/*.log`) are always plain ASCII via `jenkins_log_pipe`.

Stage wrappers (`run-ansible.sh`, `run-terraform.sh`) use `jenkins_log_pipe`, which calls `jenkins_prepare_log_output` when `BUILD_NUMBER`, `JENKINS_URL`, or `CI=true` is set. Colored mode leaves console ANSI intact; plain mode (`PLAIN_SUMMARY`) runs output through an ANSI stripper and sets `ANSIBLE_STDOUT_CALLBACK=jenkins_plain`.

| Variable | Typical Jenkins value | Role |
|---|---|---|
| `JENKINS_PLAIN_LOG` | `0` | Colored console; artifact logs remain stripped |
| `JENKINS_ANSIBLE_VERBOSE_OUTPUT` | `0` | Internal plain-callback verbosity setting |
| `JENKINS_ANSIBLE_RETRY_MAX_UPDATES` | `6` | Maximum progress lines emitted for one Ansible retry loop |
| `UI_COLOR` / `FORCE_COLOR` | `1` | Wrapper labels (`ui_kv`, banners, `PHASE:` headers) |
| `ANSIBLE_FORCE_COLOR` / `PY_COLORS` | `1` | Ansible/Pygments ANSI on console |
| `ANSIBLE_DISPLAY_OK_HOSTS` | `true` | `jenkins_plain` callback: one summarized `ok` line per task; `false` hides ok lines |
| `ANSIBLE_DISPLAY_SKIPPED_HOSTS` | `true` | Same for `skipped` hosts (one line per task, not per host); `false` hides skipped lines |
| `NO_COLOR` / `ANSIBLE_NOCOLOR` | `0` | Keep colored console output enabled |
| `JENKINS_ANSI_CONSOLE` / `ANSIBLE_CI_CONSOLE` | `1` | Colored Ansible + phase headers when AnsiColor wraps the stage |
| `JENKINS_SCRIPT_TTY` | unset | Legacy opt-in for local scripts without the log pipe |

Jenkins also sets (automatically): `BUILD_NUMBER`, `BUILD_ID`, `BUILD_URL`, `JOB_NAME`, `WORKSPACE`, `JENKINS_URL`, `NODE_NAME`, `EXECUTOR_NUMBER`, `CI=true`, and `TERM` (pipeline sets `xterm`).

Self-test: `jenkins/scripts/test-jenkins-ansi-pipe.sh`.

## Reload parameters after Jenkinsfile changes

1. Open **Build with Parameters**
2. Set **REFRESH_JENKINSFILE** = `YES`
3. Run the job — it aborts immediately after reloading the parameter UI
4. Run again with your desired stage checkboxes

Parameter help after **REFRESH_JENKINSFILE=YES**:

- **`PIPELINE_STAGES_REFERENCE`** — multiline **text** parameter (default = full stage table). Always visible on **Build with Parameters**; use this when Extended Choice long descriptions do not show in your Jenkins theme.
- **`PIPELINE_STAGES`** — short checkbox help line + per-option hints via Extended Choice `descriptionPropertyValue` (plugin-dependent; some UIs only show these in job configuration).
- Other parameters — `description` fields on boolean/string/choice params (security group, `ALLOWED_PORTS`, etc.).

### Active Directory credentials

For an AD deployment, set non-secret topology (`identity_provider`, `ad_domain`,
`ad_kdc_host`, DNS/search bases) in `config.yml` or
`ANSIBLE_GROUP_VARS_YAML`, then use the masked Jenkins parameters:

| Jenkins parameter | Ansible variable | Purpose/fallback |
|---|---|---|
| `AD_JOIN_USER` | `ad_join_user` | Realm-join account; empty uses `config.yml` |
| `AD_JOIN_PASSWORD` | `ad_join_password` | Realm-join secret; required for AD |
| `AD_KDC_ADMIN_USER` | `ad_kdc_admin_user` | CM Kerberos account manager; empty uses `AD_JOIN_USER` |
| `AD_KDC_ADMIN_PASSWORD` | `ad_kdc_admin_password` | CM credential import; empty uses `AD_JOIN_PASSWORD` |
| `AD_LDAP_BIND_DN` | `ad_ldap_bind_dn` | Full CM LDAP search bind DN; empty uses `config.yml` |
| `AD_LDAP_BIND_PASSWORD` | `ad_ldap_bind_password` | CM LDAP search secret; empty uses `AD_JOIN_PASSWORD` |

The dedicated password parameters override values from
`ANSIBLE_GROUP_VARS_YAML` and avoid displaying secrets in the multiline
configuration field. See
[`CONFIGURATION.md`](../ansible-playbooks/docs/CONFIGURATION.md#active-directory-credentials)
for CLI/Vault input and the complete option reference.

**Copy-paste `PIPELINE_STAGES` (full deploy through ECS):**

```
VALIDATE,TERRAFORM,PREREQS,PORTAL,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL,MONITORING,ECS_INSTALL,ECS_POST_INSTALL_TASKS
```

To continue through selected ECS Data Services:

```text
VALIDATE,TERRAFORM,PREREQS,PORTAL,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL,MONITORING,ECS_INSTALL,ECS_POST_INSTALL_TASKS,ECS_DATA_SERVICES
```

Optional tail stages: `ECS_POST_INSTALL_TASKS`, `ECS_DATA_SERVICES`, `STARTSTOP_AUTOMATION`, `DESTROY_STACK`. Default job checkboxes remain `VALIDATE,TERRAFORM,PORTAL,STARTSTOP_AUTOMATION` (see table below).

Each run also prints a **quick reference** in the console at **Resolve Stages** (see `echoPipelineStagesQuickReference` in the Jenkinsfile).

## Default parameter values

Defaults match `.tfvars.yaml` in the repo (refresh Jenkinsfile after updates):

| Parameter | Default |
|---|---|
| `PIPELINE_STAGES` | `VALIDATE,TERRAFORM,PORTAL,STARTSTOP_AUTOMATION` (not `CDH_INSTALL`, `MONITORING`, or `ECS_INSTALL`) |
| `DEPLOYMENT_PORTAL_ENABLED` | `true` (bootstrap Caddy portal when `MONITORING_STACK_ENABLED` and **PORTAL** stage selected) |
| `ECS_DATA_SERVICES_DEPLOY_ENABLED` | `false` (playbook 34 only when checked or an `ECS_DEPLOY_*` box is checked) |
| Internal validation checks | `TOOLS,AWS_CREDS,TFVARS,INVENTORY` |
| `ENVIRONMENT` | `development` |
| `OWNER` | `ksahu-ygulati` |
| `AWS_REGION` | `ap-southeast-1` |
| `AMI_ID` | `ami-0b27b9fc2d80a5994` (RHEL 10.2, ap-southeast-1) |
| `TFVARS_FILE` | `.tfvars.yaml` |
| `EXECUTION_BRANCH` | `main` (Git branch to checkout for the run) |
| `CREDENTIALS_USER` | `holautosa` (uses `/home/holautosa/.aws` and `~/.ssh` read-only) |
| `USE_CREDENTIALS_USER_AWS` | `true` (checked — holautosa `~/.aws`; uncheck for EC2 IAM role via IMDS) |
| Instance counts/types | Same as `.tfvars.yaml` instance_groups |

Terraform initialization is workspace-aware. The first selected Terraform,
Ansible, start/stop, or destroy phase runs `terraform init` when the checkout
has not been initialized or its Terraform configuration changed. Later phases
in the same end-to-end build reuse that initialization. A build started from a
mid-lifecycle phase still initializes automatically. Set
`TERRAFORM_INIT_FORCE=true` only to force reinitialization for troubleshooting.

If `PIPELINE_STAGES` is empty (old job config), the pipeline falls back to `VALIDATE,TERRAFORM,PORTAL,STARTSTOP_AUTOMATION`.

**Legacy token:** Saved jobs may still submit **`CDH_BASE`** — it expands to `CM_TLS_KRB_LDAP` + `CDH_INSTALL`. Run **REFRESH_JENKINSFILE=YES** after Jenkinsfile changes to reload checkboxes.

**Migrate old `PREREQS,IDENTITY,CM_INSTALL,CDH_BASE`:** check **`PREREQS,PORTAL,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL`**. Add **`VALIDATE,TERRAFORM`** if you still provision EC2 (old string omitted them). Select **`PORTAL`** explicitly when portal bootstrap is required.

## Stage checkboxes (`PIPELINE_STAGES`)

Select one or more stage checkboxes. Fixed run order (each Ansible step is its own Jenkins stage in the UI):

`VALIDATE` → `TERRAFORM` → `ECS_CLEANUP` → `PREREQS` → `PORTAL` → `IDENTITY` → `CM_INSTALL` → `CM_TLS_KRB_LDAP` → `CDH_INSTALL` → `MONITORING` → `ECS_INSTALL` → `ECS_POST_INSTALL_TASKS` → `ECS_DATA_SERVICES` → `STARTSTOP_AUTOMATION` → `DESTROY_STACK`

Selection is normalized case-insensitively, trims whitespace, accepts existing aliases (including `CDH_BASE`), and removes duplicates before execution. Stages never implicitly add `PORTAL` or `MONITORING`: selecting `MONITORING` runs only playbook **32**, so select `PORTAL` too when the Caddy foundation has not already been bootstrapped. Jenkins **Restart from Stage** reconstructs the same canonical selection from the original build parameters.

**Copy-paste (matches Jenkinsfile checkbox names):** `VALIDATE,TERRAFORM,PREREQS,PORTAL,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL,MONITORING,ECS_INSTALL,ECS_POST_INSTALL_TASKS` — also at the top of **Build with Parameters** → `PIPELINE_STAGES` description and `PIPELINE_STAGES_REFERENCE` default text. Append `ECS_DATA_SERVICES`, `STARTSTOP_AUTOMATION`, or `DESTROY_STACK` when needed.

**Portal/monitoring-only refresh:** select `PORTAL,MONITORING`. `ECS_DATA_SERVICES_DEPLOY_ENABLED` and the individual `ECS_DEPLOY_*` values are validated only when `ECS_DATA_SERVICES` is selected; stale saved values are ignored for unrelated reruns.

| Checkbox | What runs |
|---|---|
| `VALIDATE` | `validate-prereqs.sh` — standard tool, AWS, tfvars, Ansible syntax, and inventory checks (no deploy) |
| `TERRAFORM` | EC2/VPC/SG/EIP via Terraform; `inventory.ini` + `.pem` key |
| `ECS_CLEANUP` | Destructive ECS-only rebuild using playbook **98**. Requires `ECS_CLEANUP_CONFIRM=DELETE-ECS-CLUSTER-DATA`; preserves IPA, CM, base, PostgreSQL, parcels, and CSDs. |
| `PREREQS` | Ansible **phase 1** — OS prereqs playbooks 01–09 |
| `PORTAL` | Bootstrap Caddy/pgAdmin/index (`10`); before CM when `DEPLOYMENT_PORTAL_ENABLED` |
| `IDENTITY` | Ansible **phase 2** — FreeIPA or AD (`11_identity_setup.yml` → `12_setup_freeipa_server.yml` with DNS preflight + VPC forwarder); refreshes portal index (`35`). **Checkout `EXECUTION_BRANCH=main` at commit `e30c2de` or newer** — older trees used `dns_forwarders: no` → `--no-forwarders` on AWS and skipped dig preflight (IDENTITY failures: `[Errno 2]`, ~10 playbook tasks). |
| `CM_INSTALL` | Ansible **phase 3** — CM repos, Postgres, CM server + agents, license/trial |
| `CM_TLS_KRB_LDAP` | Auto-TLS, CMS, LDAP, Kerberos (27→28→29→30); portal refresh. **Checkout `EXECUTION_BRANCH=main` at commit `b03af5a` or newer** — older trees fail in `realign_cm_api_url_after_autotls_restart.yml` with task *CM API — derive API host from existing cm_api_url* (`NoneType` `.group` when `cm_api_url` has no hostname match). |
| `CDH_INSTALL` | CDH base cluster (`31_setup_base_cluster.yml`); portal refresh |
| `MONITORING` | `32_setup_monitoring_stack.yml` only (when `MONITORING_STACK_ENABLED`); requires an existing portal/Caddy foundation but does not run playbook 10 or 35 |
| `ECS_INSTALL` | ECS cluster installation/reconciliation (`33_setup_ecs_cluster.yml`), including CoreDNS; succeeds only after the Management Console is healthy |
| `ECS_POST_INSTALL_TASKS` | Recheck console health, create/reuse the automation machine-user key, assign IAM/LDAP permissions, and refresh the portal |
| `ECS_DATA_SERVICES` | Data services only (`34_setup_ecs_data_services.yml`) against an existing healthy ECS cluster; does not rerun playbook 33 |
| `STARTSTOP_AUTOMATION` | `run-ec2-startstop-automation.sh` — Ansible playbook **36** deploys/updates the helper on **ipaserver**. Running operations from Jenkins is disabled. |
| `DESTROY_STACK` | `run-destroy-stack.sh` — optional `99_cleanup.yml` (`CLEANUP_BEFORE_DESTROY`) then `terraform destroy` |

### STARTSTOP_AUTOMATION

| Parameter | Default | Purpose |
|---|---|---|
| `PIPELINE_STAGES` → **`STARTSTOP_AUTOMATION`** | checked in job defaults | Enables stage **EC2 Start/Stop Automation** (after Ansible stages). If the checkbox is missing, run **REFRESH_JENKINSFILE=YES** once. |
| `EC2_STARTSTOP_DEPLOY_SCRIPT` | `true` | Ansible **36** — template `{prefix}_cldr_ec2_strt_stp.sh` to `/root/`, mode `0755` (+ awscli). Runs after standalone **PORTAL**, or once at the start of **IDENTITY** when both stages are selected. If missing on ipaserver, check **`ls /root/*_cldr_ec2_strt_stp.sh`** and that **PORTAL** or **IDENTITY** / **STARTSTOP_AUTOMATION** ran. |
| `ENVIRONMENT` | `development` | Maps to EC2 tag **`environment`** (same as `pvc_cluster_tags.environment` / `deployment_name_prefix`). **Set this to your workspace name** (e.g. `ptgtyv1`); the Jenkins default is not your stack unless you deployed with `environment: development`. |

**EC2 start/stop:** Jenkins deploys the helper but does not invoke it. Run `/root/<prefix>_cldr_ec2_strt_stp.sh <op> <environment> <group>…` manually on ipaserver; manual **stop** prompts for `yes`. The script uses the ipaserver instance IAM role and filters by `tag:environment` plus optional `tag:Group`.

### DESTROY_STACK parameters

| Parameter | Default | Purpose |
|---|---|---|
| `PIPELINE_STAGES` → **`DESTROY_STACK`** | unchecked | Enables and confirms **Destroy Stack** (`run-destroy-stack.sh` → `terraform destroy` for this **`ENVIRONMENT`** workspace). If the checkbox is missing, run **REFRESH_JENKINSFILE=YES** once. |
| `DRY_RUN` | `false` | With **`DESTROY_STACK`**: `terraform destroy` **plan only** (no apply). |
| `CLEANUP_BEFORE_DESTROY` | `false` | When **`DESTROY_STACK`** is selected: run **`ansible-playbooks/99_cleanup.yml`** before destroy. |

Full teardown steps are also in the **`PIPELINE_STAGES_REFERENCE`** text area on **Build with Parameters** (always visible; does not control what runs).

**Copy-ready combinations:** copy the value exactly as shown into `PIPELINE_STAGES`. Stages execute in the fixed pipeline order.

| Goal | `PIPELINE_STAGES` value |
|---|---|
| Validation only | `VALIDATE` |
| Provision infrastructure only | `VALIDATE,TERRAFORM` |
| Greenfield through Cloudera Manager | `VALIDATE,TERRAFORM,PREREQS,PORTAL,IDENTITY,CM_INSTALL` |
| Greenfield CDH base cluster | `VALIDATE,TERRAFORM,PREREQS,PORTAL,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL` |
| Greenfield CDH plus monitoring | `VALIDATE,TERRAFORM,PREREQS,PORTAL,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL,MONITORING` |
| Full stack through ECS | `VALIDATE,TERRAFORM,PREREQS,PORTAL,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL,MONITORING,ECS_INSTALL,ECS_POST_INSTALL_TASKS` |
| Full stack through selected ECS Data Services | `VALIDATE,TERRAFORM,PREREQS,PORTAL,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL,MONITORING,ECS_INSTALL,ECS_POST_INSTALL_TASKS,ECS_DATA_SERVICES` |
| Existing hosts through Cloudera Manager | `VALIDATE,PREREQS,PORTAL,IDENTITY,CM_INSTALL` |
| Apply CM security to an existing CM | `VALIDATE,CM_TLS_KRB_LDAP` |
| Install CDH on an existing secured CM | `VALIDATE,CDH_INSTALL` |
| Install monitoring on existing CDH | `VALIDATE,PORTAL,MONITORING` |
| Install ECS on existing CDH | `VALIDATE,ECS_INSTALL,ECS_POST_INSTALL_TASKS` |
| Rebuild a failed/partial ECS First Run | `VALIDATE,ECS_CLEANUP,IDENTITY,CM_TLS_KRB_LDAP,ECS_INSTALL,ECS_POST_INSTALL_TASKS` plus `ECS_CLEANUP_CONFIRM=DELETE-ECS-CLUSTER-DATA` |
| Reconcile post-install tasks on existing ECS | `VALIDATE,ECS_POST_INSTALL_TASKS` |
| Install or update data services on existing ECS | `VALIDATE,ECS_DATA_SERVICES` |
| Install/update EC2 start/stop helper | `VALIDATE,STARTSTOP_AUTOMATION` |

Ansible-only stages (no `TERRAFORM`) require existing `ansible-playbooks/inventory.ini`.

Multiple Ansible checkboxes run **sequentially** (e.g. `PREREQS` + `CM_INSTALL` runs phase 1 then phase 3).

## Validation checks

The **VALIDATE** stage runs the fixed internal set `TOOLS,AWS_CREDS,TFVARS,INVENTORY`; individual validation checkboxes are no longer shown in Jenkins. Deployment runtime does not run `ansible-playbook --syntax-check`.

| Checkbox | Check |
|---|---|
| `TOOLS` | Required CLI tools on the agent (`git`, `jq`, `python3`; adds `terraform` / `ansible-playbook` when those stages are selected) |
| `AWS_CREDS` | `aws sts get-caller-identity` (credentials user or instance role) |
| `TFVARS` | Tfvars file exists; `ENVIRONMENT`, `OWNER`, `AWS_REGION` load; AWS keypair/SG checks if `TERRAFORM` is also selected |
| `INVENTORY` | `ansible-playbooks/inventory.ini` present (required for Ansible-only runs; auto-enabled if you skip `TERRAFORM` but select Ansible stages) |
`INVENTORY` is auto-added to validation when Ansible stages run without `TERRAFORM`.

For CI or manual repository validation outside deployment runtime, opt in with `VALIDATE_ANSIBLE_SYNTAX=true`; selected-stage scoping is used when `SELECTED_ANSIBLE_STAGES` is set, otherwise all numbered playbooks are checked.

## Input validation (Groovy — before checkout)

Fails fast with clear errors for:

- Empty `PIPELINE_STAGES` (unless `REFRESH_JENKINSFILE=YES`)
- Invalid `AWS_REGION`, `ENVIRONMENT`, `AMI_ID`, instance types
- Non-integer or zero counts/volume sizes
- Invalid `EXECUTION_BRANCH`, `TFVARS_FILE` path traversal

Warnings (non-blocking): ECS without CDH, CM without prereqs.

## Terraform UI overrides

Leave blank to use `.tfvars.yaml` / `.tfvars.env`:

| Parameter | Maps to |
|---|---|
| `ENVIRONMENT` | Name prefix + Terraform workspace |
| `OWNER` | EC2 owner tag |
| `AWS_REGION` | AWS region |
| `AMI_ID` | Shared AMI |
| `CLDR_MNGR_*`, `IPA_SERVER_*`, `PVCBASE_*`, `PVCECS_*` | Instance counts, types, volumes |

## Other parameters

| Parameter | Description |
|---|---|
| `DRY_RUN` | Terraform plan only / Ansible `--check --diff` |
| `TFVARS_FILE` | Relative config path (auto-detect if empty) |
| `EXECUTION_BRANCH` | Branch to checkout (default **`main`**). For fixes on `main`, use **`main` at or after `691b943`** (PORTAL) and **`b03af5a`** (CM Auto-TLS realign, PR #188); confirm **Checkout** logs the expected commit. |
| `NOTIFICATION_EMAIL` | Email recipient |
| `ANSIBLE_GROUP_VARS_YAML` | Any valid Ansible `group_vars` YAML mapping; dedicated Jenkins parameters take precedence over matching keys |
| `CM_REPO_USERNAME` | Required when `CM_INSTALL` is selected: archive.cloudera.com username |
| `CM_REPO_PASSWORD` | Required when `CM_INSTALL` is selected: archive.cloudera.com password |
| `CM_LICENSE_CONTENT` | Required when `CM_INSTALL` is selected: complete multiline Cloudera license file content |
| `MONITORING_STACK_ENABLED` | When checked (default), sets Ansible `monitoring_stack_enabled: true` for playbook `28` (Grafana/Prometheus/Alertmanager/cAdvisor). Uncheck to skip. Overrides `monitoring_stack_enabled` in `ANSIBLE_GROUP_VARS_YAML` if both are set. |

**Deployment portal (playbook 10) and CM verify (25)** use two URL verification tiers (detail: `ansible-playbooks/docs/OPERATIONS_GUIDE.md` § Service URL verification tiers):

| Tier | Checks | Jenkins typical outcome |
|---|---|---|
| **A** (service host, **required**) | Ops: `127.0.0.1:<deployment_portal_http_port> (default 81)` + Caddy **Host** vhosts (portal, pgAdmin, IPA, Grafana/Prometheus/Alertmanager). CM: manager private IP / `ansible_host` / FQDN `:7180` on `cldr-mngr` (not Caddy) | Must pass or PORTAL / CM verify fails |
| **B** (Ansible controller, **public** profile) | GET printed external URLs (portal, CM, Grafana, IPA, ECS) from the agent | **`warn`** if SG blocks ports (`deployment_external_url_verify: warn`, default on Jenkins); per-service `deployment_cm_external_url_verify`, etc. |

Private-IP URLs on the index work only inside the VPC. Ensure SG allows **81** (`deployment_portal_http_port`), **5050**, **3000**/**9090**/**9093** (monitoring UIs), **8089** (cAdvisor), **7180**/**7183**, etc. from Jenkins/office CIDRs so Tier **B** succeeds. `access-urls.txt` (`build-access-urls.sh`) lists URLs for email; Ansible logs include `CDP_ACCESS_URLS_*` and Tier **B** warnings.

**Control-plane reachability (Jenkins vs VPN / bare metal):** The Jenkins agent has **no route** to VPC `10.x` / `172.31.x` addresses. `run-ansible.sh` exports `ANSIBLE_CONTROL_VIA_JENKINS=1`; `jenkins_override.yml` sets `ansible_control_reachability: public` so CM API and portal verify never treat inventory `private_ip` as the controller target (probes delegate to `cldr-mngr` at manager IP/FQDN where needed). For **bare metal** or **in-VPC/VPN** automation runners, use default `auto` or `ansible_control_reachability: private` in `ANSIBLE_GROUP_VARS_YAML` — Tier **B** is skipped when the effective profile is not `public`.

**SSH reachability guard (separate from the above):** `ansible_control_reachability` only affects CM API / portal-verify probing, never the real SSH connection (`ansible_host`). `common_tasks/validate_ansible_ssh_reachability.yml` (imported in `00_setup_ssh_preqs.yml`, `10_setup_deployment_portal.yml`, `32_setup_monitoring_stack.yml`, `35_refresh_deployment_portal.yml`) fails fast with an actionable message when `ansible_host` looks VPC-private and the controller cannot reach it, instead of hanging on an SSH timeout. Jenkins regeneration writes public `ansible_host` values. If a bare-metal/VPN Jenkins agent legitimately has private routing and the automatic probe still misfires, bypass it per-run via `ANSIBLE_EXTRA_VARS` (space-separated `key=value` pairs consumed by `scripts/lib/ansible_env.sh` → `ansible_extra_args()`, appended as `-e` to every `ansible-playbook` call for that run):

```bash
export ANSIBLE_EXTRA_VARS='ansible_ssh_reachability_skip=true'
```

With **`caddy_vhost_enabled`**, the FreeIPA links use a lab hostname (`ipa.<ops-ip-dashed>.<base>`): default **`/ipa/modern-ui/`** plus legacy **`/ipa/ui`**. Caddy redirects `/` to modern UI and proxies **HTTP** to `<ipaserver-fqdn>` with **`Host`** and path-matched **`Referer`** upstream (cloudera-labs/openshift pattern). Playbook **10** (PORTAL stage) verifies tiers after sync; Tier **A** failures include Caddy log hints in the Ansible output.

## Ansible group_vars override (`ANSIBLE_GROUP_VARS_YAML`)

Jenkins `text` parameters render as a **multiline text area**. Any valid Ansible `group_vars` key is accepted.

- Examples: `jenkins/ansible-group-vars.example.yaml`
- Merged at runtime via `ansible-playbooks/jenkins_override.yml` + `-e @file` (not committed; never under `group_vars/all/`).
- **Variable precedence (lowest → highest):** `group_vars/all.yml` → operator [`ansible-playbooks/config.yml`](../ansible-playbooks/config.yml) (`include_vars` at playbook start) → **`jenkins_override.yml`** (`-e @file`, including keys from this textarea) → dedicated Jenkins password/boolean parameters (also written into `jenkins_override.yml`) → Jenkins controller safety defaults for reachability/verify keys (override matching textarea keys when running on the agent).
- Validation rejects only malformed YAML or a top-level value that is not a `key: value` mapping.
- Dedicated Jenkins parameters and controller safety defaults take precedence over matching textarea values.
- CM archive login: use `CM_REPO_USERNAME` / `CM_REPO_PASSWORD` (not the textarea).
- **Caddy edge port:** default **`deployment_portal_http_port: 81`** in `group_vars/all.yml` (portal/pgAdmin/monitoring/IPA vhosts). Do not paste legacy **`8088`** into the textarea. Jenkins `render-ansible-group-vars-override.py` rewrites **8088 → 81**. Open security group **81** from the Jenkins agent CIDR for portal Tier **B**; CM uses **7180**/**7183** on `cldr-mngr` (not Caddy).

### Auto-TLS force re-run (`CM_TLS_KRB_LDAP` / playbook **27**)

There is **no** dedicated Jenkins checkbox for `cm_autotls_force_run`. Use one of:

1. **`ANSIBLE_GROUP_VARS_YAML`** (recommended) — merged into `ansible-playbooks/jenkins_override.yml` via `apply-ansible-group-vars.sh` before `run-ansible.sh`:

   ```yaml
   cm_autotls_force_run: true
   ```

   Re-run **`CM_TLS_KRB_LDAP`** (or the full pipeline with that stage checked).

2. **Extra `-e` on the agent** — for custom wrappers or local `pvc_setup.sh`, export space-separated `key=value` pairs (appended after `jenkins_override.yml`):

   ```bash
   export ANSIBLE_EXTRA_VARS='cm_autotls_force_run=true'
   ```

   `scripts/lib/ansible_env.sh` → `ansible_extra_args()` passes each token as `-e`.

Standalone from `ansible-playbooks/`:

```bash
ansible-playbook -i inventory.ini 27_setup_cm_autotls.yml -e cm_autotls_force_run=true
```

## License and CM archive credentials

When **CM_INSTALL** is selected, Check Parameters requires:

1. Jenkins `CM_REPO_USERNAME`
2. Jenkins `CM_REPO_PASSWORD`
3. Jenkins `CM_LICENSE_CONTENT` containing the complete license file

Validation runs before checkout and before Terraform or Ansible mutation. The license content is written to `jenkins/artifacts/cm-license.txt` at runtime. Agent `*info.txt`, `group_vars` archive credentials, agent license files, and CM trial activation are not accepted as substitutes for a Jenkins **CM_INSTALL** run.

**PREREQS** and **IDENTITY** never need license or archive creds.

## Email notifications

Success/failure emails (Email Extension plugin) include:

- **SSH private key** (`*.pem`) attached from `jenkins/artifacts/`
- **`cm-access.txt`** — CM HTTP/HTTPS URL, admin username/password, SSH example
- **`access-urls.txt`** — Portal, pgAdmin, Grafana, CM direct vs Caddy lab URLs (also embedded in build summary and email)
- **`ca-bundles.txt`** — authoritative CA server/path inventory and collection result
- Public CA certificates when reachable: **`freeipa-ca.crt`** and
  **`cm-autotls-ca.crt`**, plus combined **`cm-ipa-ca-bundle.pem`**
- Build summary, inventory, and stage logs

SSH commands use the collected key's filename relative to your current directory:
save the attachment there, then copy the supplied `chmod 600` and `ssh -i` commands.
The SSH username uses `-l` instead of `user@host` to avoid email-client mail links.
When no key was collected, replace `./your-key.pem` with your own local key path.

CA private keys are never collected or emailed. The source paths are
`/etc/ipa/ca.crt` on the FreeIPA server and
`/var/lib/cloudera-scm-agent/agent-cert/cm-auto-in_cluster_ca_cert.pem` on
`cldr-mngr`.

`NOTIFICATION_EMAIL` defaults to `ksahu@cloudera.com`. When another authenticated user
triggers the build and Jenkins provides `BUILD_USER_EMAIL`, that address is appended and
deduplicated. CM credentials come from `group_vars/all.yml` (and Jenkins
`ANSIBLE_GROUP_VARS_YAML` overrides when set).

## Artifacts

| File | Content |
|---|---|
| `build-summary.txt` | Stages, instance counts, inventory |
| `cm-access.txt` | SSH PEM path, CM URL, CM login (after CM_INSTALL) |
| `access-urls.txt` | Portal / monitoring / Caddy / CM URLs (from Ansible `CDP_ACCESS_URLS_*` log block or inventory) |
| `terraform-*.log` | Terraform output |
| `ansible-*-phaseN.log` | Per-phase Ansible output |
| `validate-*.log` | Validation output |
| `inventory.ini`, `*.pem` | Deployment artifacts |

## Troubleshooting

### AWS credentials (`holautosa`)

Reads from **`/home/holautosa/.aws/`**. If the `jenkins` user cannot read those files directly, the pipeline stages copies into `jenkins/artifacts/` using `sudo -u holautosa cat` (holautosa files are never modified).

**Required sudoers** (on the Jenkins agent):

```
jenkins ALL=(holautosa) NOPASSWD: ALL
```

Terraform/Ansible run as **`jenkins`** (workspace owner) with staged or direct holautosa AWS credentials.

Uncheck **USE_CREDENTIALS_USER_AWS** only to use the EC2 IAM role instead of holautosa `~/.aws`.

### Credentials user (`holautosa`)

By default the pipeline uses **`CREDENTIALS_USER=holautosa`**:

- AWS: `/home/holautosa/.aws/credentials` and `config`
- SSH: `/home/holautosa/.ssh/id_rsa` or `id_ed25519` for Ansible

Files are read only — nothing is deleted or modified on the agent.

If the Jenkins `jenkins` user cannot read holautosa's files, grant read access or configure passwordless `sudo -u holautosa` for pipeline steps.

Set **AWS_USE_INSTANCE_ROLE=true** only when you want EC2 IAM role (IMDS) instead of holautosa's `~/.aws`.

### `cannot read /home/holautosa/.aws/credentials`

**Cause:** Jenkins checked out an older commit, or the agent lacks read/sudo access to holautosa's `~/.aws`.

**Fix:**

1. Rebuild on latest `main` (includes sudo staging into `jenkins/artifacts/`).
2. On the Jenkins agent, add sudoers (files on holautosa are never modified):

   ```
   jenkins ALL=(holautosa) NOPASSWD: ALL
   ```

3. Or uncheck **USE_CREDENTIALS_USER_AWS** to use the EC2 IAM role instead of holautosa `~/.aws`.

**Verify:**

```bash
sudo -u holautosa aws sts get-caller-identity
sudo -u jenkins sudo -n -u holautosa cat /home/holautosa/.aws/credentials | head -1
```

### VPC and security group (Jenkins UI)

| Parameter | Default | Meaning |
|---|---|---|
| `VPC_MODE` | `USE_DEFAULT` | Use account default VPC (`create_vpc=false`) |
| `VPC_MODE` | `CREATE_NEW` | Create VPC — set `VPC_NAME`, `VPC_CIDR_BLOCK`, `VPC_AZS`, subnets, NAT/VPN |
| `SG_MODE` | `CREATE_NEW` (default) | Terraform creates SG — set `SG_NAME`, `ALLOWED_CIDRS`, `ALLOW_ALL` |
| `SG_MODE` | `USE_EXISTING` | Lookup SG by name or `sg-id`; `EXISTING_SG_NAME` is required and the SG must already exist in the target VPC |
| `CREATE_EIP` | `true` | Elastic IP for Cloudera Manager |

#### Terraform combinations (`VPC_MODE` × `SG_MODE`)

Jenkins maps UI choices to Terraform `create_vpc` / `create_new_sg` in `apply_jenkins_pipeline_defaults()`. EC2 instances always use `module.vpc.vpc_id` and `module.security_group.security_group_id` (new or existing). `CREATE_EIP` is independent.

| `VPC_MODE` | `SG_MODE` | Supported | Behavior |
|---|---|---|---|
| `USE_DEFAULT` | `USE_EXISTING` | Yes (typical) | Default VPC + lookup SG by `EXISTING_SG_NAME` or `sg-*` in that VPC. Pre-validate checks SG exists in default VPC. |
| `USE_DEFAULT` | `CREATE_NEW` | Yes | Default VPC + Terraform creates `{ENVIRONMENT}-pvc_cluster_sg` (or `SG_NAME`). |
| `CREATE_NEW` | `CREATE_NEW` | Yes (greenfield) | New VPC + new SG in that VPC. |
| `CREATE_NEW` | `USE_EXISTING` | Conditional | SG must already exist **inside the new VPC** (name or `sg-id`). **Not** for first-time VPC create unless you import a pre-created SG — prefer `CREATE_NEW` for both on first run. |

**Not supported:** attaching to a **non-default existing VPC** without creating it (`VPC_MODE` has only `USE_DEFAULT` or `CREATE_NEW`).

**Account requirement:** `USE_DEFAULT` needs a default VPC in `AWS_REGION` (some accounts disable it).

Naming suffix in `.tfvars.yaml`: `sg_name_suffix: pvc_cluster_sg` → `{ENVIRONMENT}-pvc_cluster_sg`.

If `USE_EXISTING` fails (SG not in VPC), switch to **SG_MODE=CREATE_NEW** or set **EXISTING_SG_NAME** to a valid `sg-xxxxxxxx` ID.

The **Check Parameters** stage rejects missing or inconsistent conditional
inputs before checkout or Terraform. This includes a missing
`EXISTING_SG_NAME` for `USE_EXISTING`, missing VPC network fields for
`CREATE_NEW`, an empty restricted `ALLOWED_CIDRS` list, NAT without private
subnets, missing `CREDENTIALS_USER` when user credentials are selected, and
inconsistent ECS Data Services enable/service/stage selections.

The **Validate Prerequisites** stage also uses IAM policy simulation before
Terraform starts. The selected AWS principal must be able to create, configure,
tag, and pass the `{ENVIRONMENT}-ipaserver-ec2-ss` role and instance profile.
If permission simulation itself is denied, validation stops before any AWS
resources are changed and reports the required actions.
The `iam:PassRole` simulation includes
`iam:PassedToService=ec2.amazonaws.com`, allowing the deployment policy to
scope role passing to the EC2 instance profile rather than granting global
`iam:PassRole`.

The current account/environment policy is stored at
`jenkins/iam/e2etestkona-deployment-policy.json`. It grants the requested
service access, replaces `iam:*` with the explicit role/instance-profile actions
used by the deployment, includes `iam:SimulatePrincipalPolicy` for the Jenkins
preflight, and restricts `iam:PassRole` to EC2. Its minified document stays
within the IAM user inline-policy character limit. Repository storage does not
apply the policy to AWS; attach it to the intended Jenkins principal (`ksahu`)
or to a group containing that user.

#### IAM identity policies, resources, and principals

An IAM policy attached to a user, group, or role is an **identity policy**. It
must not contain a `Principal` element: the identity receiving the policy is
the principal. Setting `"Resource": "*"` grants the listed actions against all
supported resources; it does **not** grant those permissions to every IAM
user.

`Principal` is used in resource policies and role trust policies. Do not use
`"Principal": "*"` to share deployment permissions because it can trust
principals outside the intended users or account.

To grant the same deployment policy to multiple users:

1. Create an IAM group such as `cdp-deployers`.
2. Attach the customer-managed deployment policy to that group.
3. Add both `ksahu` and `ygulati` when both identities require access.

The Jenkins runtime receives permissions from the AWS identity in
`/home/holautosa/.aws/credentials`, not from the Terraform `OWNER` tag. Verify
the effective identity before a deployment:

```bash
sudo -u holautosa aws sts get-caller-identity
```

Attach the policy to the ARN reported by this command (or to a group containing
that user). A policy attached only to `ksahu` cannot authorize a build whose
credentials resolve to `ygulati`.

### Security group ingress rules

**Default (`ALLOW_ALL=false`, recommended):** One inbound rule — **All traffic** (protocol `-1`, ports 0–0) from **ALLOWED_CIDRS** only. Set office/Jenkins agent IPs as `/32` in **ALLOWED_CIDRS**. This restricts **who** can connect, not **which ports** — every allowed source can use any protocol/port (SSH, CM UI, Kerberos, etc.).

**Open to world (`ALLOW_ALL=true`):** One inbound rule — **All traffic** from **0.0.0.0/0** (ignores **ALLOWED_CIDRS** for external ingress). Again, **all ports** from the internet — not a port whitelist.

**Jenkins settings (`SG_MODE=CREATE_NEW`):**

| Parameter | Recommended | Notes |
|---|---|---|
| `ALLOW_ALL` | **unchecked** (`false`) | All protocols/ports from **ALLOWED_CIDRS** only |
| `ALLOWED_CIDRS` | Your office/Jenkins IPs as `/32` | Include Jenkins agent egress IP for Ansible SSH; JSON array |
| `ALLOWED_PORTS` | *(ignored by Terraform)* | Does **not** limit ingress when `ALLOW_ALL` is true or false. Default `[22,443,80,7180,7183,7182]` is for tfvars compatibility / documentation of common CM ports only |
| `CLDR_EIP_NAME` | empty → `{ENVIRONMENT}-cldr-mngr-eip` | Name tag for CM Elastic IP when `CREATE_EIP=true`; unrelated to SG port rules |

**If you need port-only ingress (e.g. TCP 22 + 7180 only):** the pipeline’s `CREATE_NEW` SG module does not support that via **ALLOWED_PORTS**. Use **SG_MODE=USE_EXISTING** with a hand-tuned SG in AWS, or extend `terraform-code/cloudera-pvc-terraform/modules/security-group/`.

**Examples:**

```
ALLOWED_CIDRS=["137.83.231.109/32","54.254.32.236/32"]   # compact JSON — no spaces after commas
```

`.tfvars.yaml` uses the same compact format:

```yaml
allow_all: false
allowed_cidrs: '["137.83.231.109/32", ...]'
```

**Fix existing SG:** Re-run the Jenkins **TERRAFORM** stage on latest `main` with `SG_MODE=CREATE_NEW` and the settings above. Terraform updates ingress rules in place when the SG is already in state (see [Re-run same environment](#re-run-same-environment-ptgty-etc)). Console should show `[tfvars] Security group: allow_all=false allowed_cidrs=[...]` in the log.

**Verify in AWS:** Inbound rules should show **All traffic** (`-1`) from your CIDRs (or `0.0.0.0/0` when `ALLOW_ALL=true`), not per-port TCP rules or a useless TCP rule on port 0.

### Terraform state on Jenkins (holautosa — PSEAutomation pattern)

Jenkins uses **`CleanBeforeCheckout`** — the workspace is wiped each build. State is **not** stored in S3.

Following [PSEAutomation DeployHoL](https://github.com/cloudera/PSEAutomation/blob/main/OnCloud/AWS/build/Jenkinsfile.DeployHoL), persistent files live under holautosa:

```
/home/holautosa/HOL_AUTO_EXEC_DIR/cdp-onprem-automation/<ENVIRONMENT>/
  terraform/   # terraform.tfstate, terraform.tfstate.d/, *.pem
  ansible/     # inventory.ini, sshkey.pem
```

Each build restores state from holautosa before Terraform/Ansible and persists it back after apply. No S3 backend bucket is created or required.

`state_manifest.json` under the environment dir records the last successful persist (build number, git commit, keypair name, PEM/inventory checksums, Terraform state serial). Ansible and Terraform stages log it at startup — use it to spot PEM/inventory drift between builds.

The deployment job disables concurrent builds. Jenkins workspaces are isolated,
but the holautosa environment directory is intentionally shared; parallel
builds could otherwise mix Terraform state, PEM files, and obsolete public-IP
inventory. A second build queues until the active build finishes.

`.terraform/` (provider/module cache) is **not** persisted — `terraform init` recreates it each build. Jenkins logs should show `State restore v2 (state files only; no .terraform cache)`.

**Why mismatches still happen (and how we mitigate them):**

| Layer | What it holds | Failure mode |
|---|---|---|
| Jenkins workspace | Fresh git checkout every build | Anything not restored from holautosa is lost |
| holautosa | `terraform.tfstate`, `*.pem`, optional `inventory.ini` copy | PEM missing → SSH fails even when AWS keypair exists |
| AWS | Live EC2, keypairs, SG rules | Source of truth for running infra |
| Jenkins job params | Saved parameter values | Can disagree with tfvars until `REFRESH_JENKINSFILE=YES` |
| Inventory | Regenerated from Terraform **public** IPs | Stale private IPs if restore overwrote inventory (fixed: Ansible restore skips `inventory.ini`) |

Ansible-only runs now **restore Terraform state + init** before regenerating inventory, so holautosa remains the single source of truth across stage splits.

**One-time agent cleanup** (if an older build left a bad module cache):

```bash
sudo rm -rf /home/holautosa/HOL_AUTO_EXEC_DIR/cdp-onprem-automation/ptgty/terraform/.terraform
sudo rm -rf /var/lib/jenkins/workspace/cdp-onprem-automation-deploy/terraform-code/cloudera-pvc-terraform/.terraform
```

If **Checkout** fails on `ansible-playbooks/callback_plugins/__pycache__` (Permission denied during `git clean`), the **Prepare Workspace** stage runs `jenkins/scripts/clean-workspace-pycache.sh` (sudo when needed, then `chown` the workspace back to the Jenkins user so `.git/objects` stays writable). One-time agent fix if a prior build left root-owned objects: `sudo chown -R jenkins:jenkins "$WORKSPACE"` then re-run the job.

The pipeline disables Declarative Pipeline's implicit checkout and uses its
controlled **Checkout** stage instead. That stage runs `git remote prune origin`
and enables Jenkins' `PruneStaleBranch` extension before fetching. This repairs
file/directory ref conflicts such as an old
`origin/stable/portal-session-auth` tracking ref blocking a newer
`origin/stable` branch. The cleanup post-action uses pipeline `echo`, so a
checkout failure cannot produce a second `MissingContextVariableException`
merely while printing the cleanup message.

**Required sudoers** (same as AWS creds):

```
jenkins ALL=(holautosa) NOPASSWD: ALL
```

The pipeline creates dirs as `holautosa`, then `chown`s `cdp-onprem-automation/` to `jenkins` (PSEAutomation pattern) so later builds can read/write state without sudo.

### Re-run same environment (`ptgty`, etc.)

Terraform workspace state is per `ENVIRONMENT` under holautosa. On re-runs:

| Resource | First run | Re-run behavior |
|---|---|---|
| **Key pair** | Created in AWS + `.pem` in workspace | If AWS key exists but not in state → adopt existing key (reuse `.pem` from workspace/artifacts) |
| **Security group** (`SG_MODE=CREATE_NEW`) | Created in AWS | If SG exists but not in state → **import** into Terraform so ingress rules can be updated in place |
| **Security group** (`SG_MODE=USE_EXISTING`) | Data source lookup only | No create/import — rules are **not** managed by Terraform |

SG ingress **can** be updated by Terraform when the SG is in state (`CREATE_NEW` + import or first successful apply). `USE_EXISTING` only attaches the SG to instances; it does not change rules.

Duplicate errors (`InvalidKeyPair.Duplicate`, `InvalidGroup.Duplicate`) are handled automatically by `reconcile_terraform_resources.sh` before `terraform plan`.

### SSH key pair (Jenkins)

Jenkins **always creates a new EC2 key pair** per run using the tfvars naming convention:

```
{ENVIRONMENT}-{keypair_name_suffix}
```

Default suffix: `pvc-new-keypair` (e.g. `ptgty-pvc-new-keypair` when `ENVIRONMENT=ptgty`).

Terraform writes `{KEYPAIR_NAME}.pem` to the terraform directory; the wrapper copies it to `ansible-playbooks/sshkey.pem`. Ansible uses that PEM before holautosa `~/.ssh`.

Override suffix in `.tfvars.yaml`:

```yaml
keypair_name_suffix: pvc-new-keypair
```

### `no matching EC2 Key Pair found`

**Cause:** Older builds used `create_keypair: false` with a missing `existing_keypair_name`.

**Fix:** Rebuild on latest `main` — Jenkins forces `create_keypair: true` automatically.

### `InvalidGroupId.Malformed` / security group name

**Cause:** Older Terraform module only accepted `sg-...` IDs; tfvars often use a **group name** (e.g. `testing-pvc_cluster_sg`).

**Fix:** Latest `main` resolves SG by name or ID. Rebuild on latest `main`, or set `existing_sg_name` to a valid `sg-xxxxxxxx` ID.

### `InvalidClientTokenId`

**Fix:** Ensure `/home/holautosa/.aws/credentials` is valid. Keep **USE_CREDENTIALS_USER_AWS** checked (default) when using holautosa creds.

### Ansible SSH connectivity (unreachable hosts)

**Symptoms:** Ansible stage fails with SSH timeouts, `UNREACHABLE`, or `[ansible-preflight] FAIL` in the console.

**Common causes:**

| Cause | Fix |
|---|---|
| Stale `inventory.ini` with **private** IPs (`10.x.x.x`) | Inventory is regenerated from Terraform outputs before each Ansible stage (`regenerate-inventory-from-terraform.sh`). Holautosa restore no longer overwrites `inventory.ini` — only SSH keys. |
| Jenkins agent IP not in security group | Preflight logs `Jenkins/agent egress IP: …` — add that `/32` to **ALLOWED_CIDRS** when `SG_MODE=CREATE_NEW` and `ALLOW_ALL=false`, or update the existing SG for `USE_EXISTING`. |
| Wrong SSH key or permissions | Terraform PEM is copied to `ansible-playbooks/sshkey.pem` (mode `600`). Ansible connects as `ec2-user` (`group_vars/all.yml`) with `become`; `00_setup_ssh_preqs.yml` enables root login afterward. |
| Ansible-only run without Terraform | Run `VALIDATE` + `TERRAFORM` once, or ensure holautosa has current state and regenerate inventory manually: `./jenkins/scripts/regenerate-inventory-from-terraform.sh` |
| Fresh install selected Ansible stages but omitted `TERRAFORM` | Inventory regeneration now fails immediately when the selected Terraform workspace contains zero instances. Rebuild with `VALIDATE,TERRAFORM,...`; PREREQS no longer succeeds by skipping every managed-host play. |

**Preflight:** `jenkins/scripts/ansible-connectivity-preflight.sh` requires at
least one inventory host and SSH-tests up to five hosts before playbooks run.

**CM credentials warning (phase 1–2):** `No CM archive credentials from env or *info.txt` is expected for `PREREQS` / `IDENTITY` — CM archive login is only required from phase 3 (`CM_INSTALL`) onward.

### Missing license or CM credentials (`CM_INSTALL`)

| Symptom | Fix |
|---|---|
| `CM_LICENSE_CONTENT is required when CM_INSTALL is selected` | Paste the complete license file into the Jenkins `CM_LICENSE_CONTENT` parameter |
| `CM_REPO_USERNAME` / `CM_REPO_PASSWORD` required | Set both Jenkins archive credential parameters |

These errors are reported by **Check Parameters** before checkout. Standalone Ansible runs may still use documented playbook variables or files, but Jenkins `CM_INSTALL` requires explicit job parameters.

## Local testing

```bash
export BUILD_NUMBER=local PIPELINE_STAGES=VALIDATE VALIDATION_CHECKS=TOOLS,TFVARS
./jenkins/scripts/validate-prereqs.sh
```

See [main README](../README.md) for tfvars layout and Ansible phases.
