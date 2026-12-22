# CDP On-Prem Automation — Cloudera Data Platform

End-to-end automation for provisioning infrastructure and deploying **Cloudera Private Cloud** (Base + ECS) with **Terraform** and **Ansible**.

Supports **RHEL/Rocky/Alma** and **Ubuntu 22.04/24.04**, with **FreeIPA** or **Active Directory** for identity, and **public or internal** Cloudera archive repositories (RPM mirror on RHEL, apt mirror on Ubuntu).

**Cluster DNS domain:** greenfield FreeIPA defaults use **`cldr.internal.arpa`** (private zone under the IANA `.arpa` infrastructure TLD). Validation allows `*.internal.arpa`, `*.local.arpa`, and `*.home.arpa` (RFC 8375) while blocking bare `.local` / `.internal` suffixes. Ozone acceptance of `*.internal.arpa` is not confirmed — see [OPERATIONS_GUIDE.md](ansible-playbooks/docs/OPERATIONS_GUIDE.md). Override via `ipaserver_domain` in `config.yml` or Jenkins `ANSIBLE_GROUP_VARS_YAML`; brownfield opt-out: `cluster_domain_skip_ozone_hostname_validation`.

## Table of contents

- [Architecture at a glance](#architecture-at-a-glance)
- [Quick start (AWS)](#quick-start-aws)
- [Capacity planning and live ECS report](#capacity-planning-and-live-ecs-report)
- [Infrastructure cost reporting](#infrastructure-cost-reporting)
- [Configuration files](#configuration-files)
- [CDH base cluster deployment](#cdh-base-cluster-deployment)
- [Deployment portal and monitoring](#deployment-portal-caddy-index--pgadmin)
- [ECS Data Services deployment](#ecs-data-services-deployment)
- [Documentation map](#documentation)
- [Default versions](#default-versions)
- [Repository layout](#repository-layout)
- [Ansible phases](#ansible-phases-summary)
- [Jenkins CI/CD](#jenkins-cicd)
- [Troubleshooting](#troubleshooting--ui--dry-run-not-showing)

## Architecture at a glance

```mermaid
flowchart LR
  Operator[Operator] --> Entry[Jenkins or local wrappers]
  Entry --> TF[Terraform]
  TF --> Inventory[inventory.ini + SSH keys]
  Entry --> Ansible[Ansible phase orchestration]
  Inventory --> Ansible

  Ansible --> Identity[FreeIPA or Active Directory]
  Ansible --> CM[PostgreSQL + Cloudera Manager]
  CM --> Base[CDP Base cluster]
  Base --> ECS[Private Cloud ECS]
  ECS --> DS[CDW / CDE / CAI / Model Registry]

  Ansible --> Ops[Deployment portal + monitoring]
  Ops --> Portal[Caddy portal / pgAdmin]
  Ops --> Metrics[Prometheus / Grafana / Alertmanager / exporters]
  Metrics --> Hosts[All inventory hosts]
  Metrics --> ECS
```

Terraform owns infrastructure and inventory. Ansible owns product deployment
and reconciliation. Jenkins and the shell wrappers orchestrate those same
standalone entry points; playbooks do not depend on Jenkins-only paths.

## Quick start (AWS)

```bash
mkdir -p cdp_deployment_dir && cd cdp_deployment_dir

wget https://raw.githubusercontent.com/kuldeepsahu1105/cdp-onprem-automation/refs/heads/main/clone_and_run_terraform.sh
wget https://raw.githubusercontent.com/kuldeepsahu1105/cdp-onprem-automation/refs/heads/main/clone_and_run_pvc_automation.sh
wget https://raw.githubusercontent.com/kuldeepsahu1105/cdp-onprem-automation/refs/heads/main/.tfvars.env
# Or use YAML instead of .tfvars.env:
# wget https://raw.githubusercontent.com/kuldeepsahu1105/cdp-onprem-automation/refs/heads/main/.tfvars.yaml

chmod +x clone_and_run_*.sh
# Choose ONE config; YAML wins when both are present.
vi .tfvars.env
# Or: vi .tfvars.yaml
# Complete the configuration checklists linked below before running:
./clone_and_run_terraform.sh      # provision EC2 + inventory
./clone_and_run_pvc_automation.sh # run Ansible deployment
```

Wrapper scripts clone this repo and handle dependencies automatically. See [READme.adoc](READme.adoc) for the full AWS/Terraform workflow, instance sizing, and configuration options.

## Capacity planning and live ECS report

- **Static sizing report:** [`ansible-playbooks/docs/CAPACITY_REQUIREMENTS.md`](ansible-playbooks/docs/CAPACITY_REQUIREMENTS.md)
- **Live read-only reporter:** [`ansible-playbooks/report_ecs_capacity.sh`](ansible-playbooks/report_ecs_capacity.sh)

The static report documents the configured CM, PostgreSQL, FreeIPA, Base,
ECS, Hive, Impala, Trino, CDE, CAI, and Model Registry requirements. The
script reads the current Kubernetes cluster and generates Markdown containing
node allocatable capacity, namespace requests, Pending workloads, detailed
container requests/limits, PVCs, and YuniKorn queues.

Run it from a repository checkout on the ECS master or any host whose current
`kubectl` context can read the cluster:

```bash
cd ansible-playbooks
./report_ecs_capacity.sh --output /tmp/ecs-capacity.md

# Limit detailed output to one or more Data Service namespaces:
./report_ecs_capacity.sh \
  --namespace compute-hive-vw \
  --namespace impala-impala-vw \
  --namespace trino-trino-vw \
  --output /tmp/cdw-capacity.md
```

If the repository is not present on the ECS master, download the script from
the integration branch or a pinned commit:

```bash
REPO_REF=cursor/integration-testing-40f5
curl -fsSL \
  "https://raw.githubusercontent.com/kuldeepsahu1105/cdp-onprem-automation/${REPO_REF}/ansible-playbooks/report_ecs_capacity.sh" \
  -o /tmp/report_ecs_capacity.sh
chmod +x /tmp/report_ecs_capacity.sh
/tmp/report_ecs_capacity.sh --output /tmp/ecs-capacity.md
```

The report is written only to the path passed with `--output`; view it with
`less /tmp/ecs-capacity.md` or copy that file to your workstation.

**Before running:** follow the [AWS file/parameter checklist](READme.adoc#operator-editing-checklist)
and the [Ansible configuration checklist](ansible-playbooks/docs/CONFIGURATION.md#operator-editing-checklist).
In `vi`, press `i` to edit, then `Esc` and `:wq` + Enter to save/quit;
`:q!` + Enter discards unsaved edits. Replace example accounts, addresses,
AMI IDs, domains, and lab passwords; never commit credentials, private keys,
licenses, Terraform state, or plan files.

## Infrastructure cost reporting

Use [the cost reporting guide](docs/COST_REPORTING.md) for Terraform or Ansible
inventory imports, AWS Pricing and Cost Explorer evidence, operator-supplied
Nutanix/bare-metal rate cards, and a **separate** billing ledger. `make
cost-report` defaults `COST_LIVE_COLLECTION=true`: AWS inventories use the AWS
CLI to record private evidence before invoking the audited renderer; non-AWS
inventories skip AWS collection and use manual rates. Set
`COST_LIVE_COLLECTION=false` for recorded-input-only operation. Cost reporting
is never invoked by deployment playbooks/wrappers. Unknown prices stay `null`;
estimates are never presented as invoices.

## Configuration files

Use **either** `.tfvars.env` (shell) **or** `.tfvars.yaml` (structured YAML) in your working directory:

| File | Format | Notes |
|---|---|---|
| `.tfvars.env` | Shell variables | Traditional format; sources shared lib from cloned repo |
| `.tfvars.yaml` | YAML | Easier to read/edit; requires `python3` (PyYAML auto-installed if missing) |

Resolution order: `TFVARS_FILE` (if set) → `.tfvars.yaml` → `.tfvars.yml` → `.tfvars.env`

```bash
# Optional: point to a custom config path
export TFVARS_FILE=/path/to/my-config.yaml
./clone_and_run_terraform.sh
```

Both formats set the same variables and produce the same `TF_VARS` for Terraform. Sections are aligned between `.tfvars.env` and `.tfvars.yaml`:

| Section | Variables |
|---|---|
| General | `AWS_REGION`, `OWNER`, `ENVIRONMENT` |
| CPU architecture | `CPU_ARCHITECTURE` (`x86_64` \| `arm64`), `APPLY_GRAVITON_DEFAULTS`, `AUTO_RESOLVE_ARM64_AMI`, `ECS_DEPLOY_ON_ARM64` |
| Terraform resource mode | `CREATE_VPC`, `CREATE_NEW_SG`, `CREATE_KEYPAIR`, `CREATE_EIP` |
| Existing AWS resources | `EXISTING_SG_NAME`, `EXISTING_KEYPAIR_NAME` (when create flags are `false`) |
| New VPC / SG / keypair | `VPC_*`, `SG_NAME`, `ALLOWED_CIDRS`, `KEYPAIR_NAME`, `CLDR_EIP_NAME` (when create flags are `true`) |
| Cloudera versions | `CM_VERSION`; optional commented `CDH_VERSION`, `ECS_PVC_DS_VERSION` (Ansible deploy uses `ansible-playbooks/config.yml`) |
| AMI | `AMI_ID` (shared across instance groups) |
| Instance groups | `CLDR_MNGR_*`, `IPA_SERVER_*`, `PVCBASE_*`, `PVCECS_*` |
| Tooling | `TERRAFORM_VERSION` (default `latest`, at bottom of file) |

When `EXISTING_SG_NAME` and `EXISTING_KEYPAIR_NAME` are set, use `CREATE_NEW_SG=false` and `CREATE_KEYPAIR=false` — no other duplicate true/false flags needed. `CREATE_VPC=false` uses the account default VPC.

```bash
# .tfvars.env — typical existing-resources layout
CREATE_VPC="false"
CREATE_NEW_SG="false"
CREATE_KEYPAIR="false"
EXISTING_SG_NAME="testing-pvc_cluster_sg"
EXISTING_KEYPAIR_NAME="kuldeep-pvc-session"
```

CDH and ECS **deploy versions** are applied by Ansible (`ansible-playbooks/config.yml`). Optional `CDH_VERSION` / `ECS_PVC_DS_VERSION` comments in tfvars are for reference only.

## CDH base cluster deployment

The CDP **base cluster** is deployed by Ansible playbook `31_setup_base_cluster.yml` after Cloudera Manager, Auto-TLS, CMS, LDAP, and Kerberos are in place. By default it installs HDFS, Ozone, YARN, Tez, Spark3 on YARN, Hive, Hive on Tez, HBase, Hue/Data Explorer, Impala, Kafka, ZooKeeper, Ranger, Atlas, Solr, Knox, and Core Settings. Iceberg support is provided through Hive, Impala, and Spark3. Optional Phoenix, NiFi, NiFi Registry, and DataViz services are off unless enabled in `base_cluster_install_services`.

### Terraform instance groups (infrastructure)

| Group | `.tfvars.env` variables | Default | Purpose |
|---|---|---|---|
| `cldr_mngr` | `CLDR_MNGR_COUNT`, `CLDR_MNGR_INSTANCE_TYPE`, `CLDR_MNGR_VOLUME_SIZE` | 1 × m6a.4xlarge, 300 GB | Cloudera Manager, management services, and embedded PostgreSQL |
| `ipa_server` | `IPA_SERVER_COUNT`, `IPA_SERVER_INSTANCE_TYPE`, `IPA_SERVER_VOLUME_SIZE` | 1 × m6a.large, 250 GB | FreeIPA identity, Kerberos, CA, and DNS |
| `pvcbase_master` | `PVCBASE_MASTER_COUNT`, `PVCBASE_MASTER_INSTANCE_TYPE`, `PVCBASE_MASTER_VOLUME_SIZE` | 1 × m6a.4xlarge, 400 GB | Base cluster master |
| `pvcbase_worker` | `PVCBASE_WORKER_COUNT`, `PVCBASE_WORKER_INSTANCE_TYPE`, `PVCBASE_WORKER_VOLUME_SIZE` | 3 × m6a.4xlarge, 400 GB | Base cluster workers |

### Ansible inventory groups

| Group | Maps from Terraform | Required host vars |
|---|---|---|
| `base-masters` | `pvcbase_master` | `ansible_host`, `private_ip`, `cldr_hostname` |
| `base-workers` | `pvcbase_worker` | same |

Terraform generates `inventory.ini` with these groups when you run `clone_and_run_terraform.sh`.

### Key Ansible variables (`config.yml`)

| Variable | Default | Description |
|---|---|---|
| `cdh_version` | `7.3.5` | CDH Runtime release; archive path normalizes to `7.3.5.0` |
| `cdh_basecluster_name` | `<deployment_name_prefix>-base-cluster` | Cluster name in Cloudera Manager (`base-cluster` when the prefix is empty); default-name reruns safely adopt legacy `CDP-base-cluster` / `CDH-Cluster` registrations by host ownership |
| `base_cluster_master_group` | `base-masters` | Inventory group for master host |
| `base_cluster_worker_group` | `base-workers` | Inventory group for worker hosts |
| `base_cluster_install_services` | see `all.yml` | Per-service booleans for base cluster create |
| `cdh_parcel_os_suffix` | `auto` | Parcel OS suffix: `auto`, `el8`, `el9`, `el10`, `jammy`, `noble`, or matching `.aarch64le` variants |
| `cdh_parcel_target_group` | `base-workers` | Group used to auto-detect worker OS for parcel suffix |
| `cm_repo_source` | `public` | `public` = archive.cloudera.com/p/; `internal` = mirror on cldr-mngr |
| `cm_repo_username` / `cm_repo_password` | — | Required archive credentials |
| `parcel_repo` | computed | CDH parcel download URL (public or internal mirror) |

Spark is bundled in the CDH parcel for `>= 7.3.1` — no separate SPARK3 download is needed.

```bash
# Override at deploy time (example)
ansible-playbook -i inventory.ini 31_setup_base_cluster.yml \
  -e cdh_version=7.3.5 \
  -e cdh_parcel_os_suffix=noble
```

## Deployment portal (Caddy index + pgAdmin)

`10_setup_deployment_portal.yml` installs the **ops stack** on **`ipaserver`** when `[ipaserver]` exists, otherwise **`cldr-mngr`** (`deployment_portal_host_group: auto`). It can also run independently against another inventory and custom portal/database groups; see [Run the deployment portal independently with another inventory](ansible-playbooks/docs/OPERATIONS_GUIDE.md#run-the-deployment-portal-independently-with-another-inventory). Ansible renders **`docker-compose.yml`** plus a companion **`.env`** under `/opt/cldr-deployment-portal` and `/opt/cldr-monitoring` (paths from `deployment_portal_config_dir` / `monitoring_config_dir`) so bind mounts, ports, and credentials stay out of the compose file — re-run **PORTAL** / **MONITORING** after changing `group_vars`.

| Service | Port / path |
|---------|-------------|
| **Caddy deployment index** | `81` on ops host **public IP** (Jenkins / browser); use **private IP** only from same VPC |
| **pgAdmin** | `5050` (connects to CM PostgreSQL on `cldr-mngr`) |
| **Grafana** | host **`3000/grafana/`** (`monitoring_grafana_host_port`); also Caddy `81/grafana/` or lab vhost |
| **Prometheus** | host **`9090/prometheus/`**; also Caddy path or vhost |
| **Alertmanager** | host **`9093/alertmanager/`**; also Caddy path or vhost |
| **cAdvisor** | `8089` |

Current explicit stable pins (audited **2026-12-17**) are Caddy **2.11.9**, pgAdmin **9.20.0**, Prometheus **3.17.0**, Grafana **13.4.0**, Alertmanager **0.35.1**, cAdvisor **0.61.1**, blackbox exporter **0.30.0**, node exporter **1.13.1**, and process exporter **0.8.7**. FreeIPA server and client packages use the newest versions available from the configured supported OS repositories.

`monitoring_stack_enabled` defaults to **`true`** (Grafana included). Disable with `monitoring_stack_enabled: false` or run playbook **32** later. Extend the index via `deployment_portal_extra_links` and `deployment_portal_data_service_links`.

### Direct-IP portal and optional Caddy vhosts

The default `caddy_vhost_enabled: false` mode requires no public DNS. Use the
ops host IP with direct ports or Caddy paths:

`http://<ops-ip>:81/` → deployment portal index
`http://<ops-ip>:5050/` → pgAdmin
`http://<ops-ip>:3000/grafana/` or `http://<ops-ip>:81/grafana/` → Grafana
`http://<ops-ip>:9090/prometheus/` or `http://<ops-ip>:81/prometheus/` → Prometheus
`http://<ops-ip>:9093/alertmanager/` or `http://<ops-ip>:81/alertmanager/` → Alertmanager

Cloudera Manager and ECS console use **direct** URLs on `cldr-mngr` (`:7180`/`:7183`) and `https://<ecs_console_host_prefix>.<ecs_app_domain>` (default `console-cdp`) — not Caddy.

To opt into per-service hostnames without custom DNS, set
`caddy_vhost_enabled: true` and `caddy_vhost_dns_mode: classic_nipio`.
For an owned wildcard DNS suffix, set `caddy_vhost_public_base` explicitly.

Playbooks **28** / **31** verify portal URLs after sync: direct `http://<ops-ip>:81/`, printed access URLs, and Caddy vhost routes (via `Host` header on `127.0.0.1`). IPA vhost checks also confirm FreeIPA responds to its FQDN `Host` header locally on `ipaserver`.

```bash
ansible-playbook -i inventory.ini 10_setup_deployment_portal.yml
ansible-playbook -i inventory.ini 32_setup_monitoring_stack.yml
```

In Jenkins, select **`PORTAL,MONITORING`** to refresh both stacks. Saved ECS Data Services checkboxes are ignored unless **`ECS_DATA_SERVICES`** is selected, so they do not block a portal/monitoring-only rerun.

## ECS (Data Services) deployment

**ECS** (Cloudera Data Services / Experience Cluster) runs on dedicated nodes and is deployed by `33_setup_ecs_cluster.yml`. It requires the base CDH cluster (`26`) and wildcard DNS (`*.apps.<domain>`) when using FreeIPA.

### Terraform instance groups (infrastructure)

| Group | `.tfvars.env` variables | Default | Purpose |
|---|---|---|---|
| `pvcecs_master` | `PVCECS_MASTER_COUNT`, `PVCECS_MASTER_INSTANCE_TYPE`, `PVCECS_MASTER_VOLUME_SIZE` | 1 × m6a.8xlarge, 1300 GB | ECS control-plane node |
| `pvcecs_worker` | `PVCECS_WORKER_COUNT`, `PVCECS_WORKER_INSTANCE_TYPE`, `PVCECS_WORKER_VOLUME_SIZE` | 7 × m6a.8xlarge, 1300 GB | ECS worker nodes (32 vCPU, 128 GiB each) |

ECS nodes need larger root volumes (default 1300 GB) for Docker, Longhorn, and local storage.

### Ansible inventory groups

| Group | Maps from Terraform | Required host vars |
|---|---|---|
| `ecs-masters` | `pvcecs_master` | `ansible_host`, `private_ip`, `cldr_hostname` |
| `ecs-workers` | `pvcecs_worker` | same |

Set `PVCECS_*_COUNT=0` in tfvars to skip ECS infrastructure entirely, or leave groups empty and ECS deployment is skipped automatically.

### Key Ansible variables (`config.yml`)

| Variable | Default | Description |
|---|---|---|
| `ecs_deploy_enabled` | `auto` | `auto` = deploy when ecs inventory groups exist; `true` / `false` to force |
| `ecs_cluster_name` | `<deployment_name_prefix>-ecs-cluster` | ECS cluster name in Cloudera Manager (`ecs-cluster` when the prefix is empty); reruns adopt legacy `ECS-Cluster` |
| `ecs_cluster_master_group` | `ecs-masters` | Inventory group for ECS master |
| `ecs_cluster_worker_group` | `ecs-workers` | Inventory group for ECS workers |
| `ecs_pvc_ds_version` | `1.5.5-h40000` | CDS repo tag (CDS 1.5.5) |
| `ecs_pvc_repository_url` | computed | `https://archive.cloudera.com/p/cdp-pvc-ds/<version>` |
| `ecs_parcel_repo_url` | computed | ECS parcel repo under CDS path |
| `ecs_parcel_version` | `""` | Optional override; resolved from the pinned ECS repository manifest when empty |
| `ecs_application_domain` | `<cluster_domain>` | Parent domain passed to CM and embedded ECS control-plane installation |
| `ecs_app_domain` | `apps.<ecs_application_domain>` | Effective ECS ingress suffix for console and service URLs |
| `ecs_docker_data_path` | `/mnt/docker` | Docker data directory |
| `ecs_lso_data_path` | `/ecs/local` | Local storage operator path |
| `ecs_longhorn_data_path` | `/ecs/longhorn-storage` | Longhorn persistent volume path |
| `ecs_longhorn_replication` | `2` | Longhorn replica count |
| `ecs_control_plane_database_mode` | `embedded` | `embedded` or `existing` (external DB needs full config) |
| `ecs_control_plane_vault_mode` | `embedded` | Vault storage mode |
| `ecs_k8s_webui_secret_admin_token` | `ChangeMe@ECS-WebUI` | Internal Kubernetes WebUI service token passed to ECS installation; not an end-user login and not displayed in the portal — change before deploy |

Compatible with CDH 7.3.2: CDS 1.5.5+ (see Cloudera release matrix).

```bash
# ECS only (after base cluster is up)
cd ansible-playbooks
DEPLOY_PHASE=5 ./pvc_setup.sh

# Or run playbook directly
ansible-playbook -i inventory.ini 33_setup_ecs_cluster.yml \
  -e ecs_pvc_ds_version=1.5.5-h40000
```

### ECS cleanup toggles (`99_cleanup.yml`)

| Variable | Default | Description |
|---|---|---|
| `cleanup_delete_ecs_cluster` | `false` | Delete ECS cluster via CM API + node cleanup |
| `cleanup_reset_iptables` | `false` | Reset iptables on ECS nodes |
| `cleanup_ecs_remove_docker_registry` | `true` | Remove local Docker registry |
| `cleanup_ecs_run_rke2_killall` | `true` | Run rke2-killall on ECS nodes |

For a preview-first base/ECS rebuild that preserves CM, agents, parcels, CSDs,
repositories, PostgreSQL databases, roles, and contents:

```bash
cd ansible-playbooks
./cleanup-cluster-services.sh --scope all
./cleanup-cluster-services.sh --scope all --execute
```

ECS execution is destructive to the configured ECS storage paths and refuses
to proceed while any of those paths is mounted. Full `cleanup_e2e=true` removes
CM, agents, supervisor state, parcels/CSDs, and service state; it clears
configured database schema objects while retaining database containers and
roles unless PostgreSQL removal is explicitly enabled.

### Manual incomplete ECS cleanup from IPAServer

Use this only when ECS First Run is incomplete and CM stop repeatedly reports a
missing Kubernetes workload. Stop the Jenkins build first. Run from IPAServer
against the manager's private FQDN/IP; never use its public EIP from inside the
VPC.

Create a protected temporary credential file:

```bash
export CM='https://cldr-mngr.cldr.internal.arpa:7183/api/v58'
export CLUSTER='e2etestkona-ecs-cluster'

read -rsp 'CM admin password: ' CM_PASS; echo
CM_PASS="$CM_PASS" python3 -c \
  'import json, os; print(json.dumps({"cm_user":"admin","cm_pass":os.environ["CM_PASS"]}))' \
  >/tmp/cm-auth.json
chmod 600 /tmp/cm-auth.json
unset CM_PASS
```

List active commands:

```bash
ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/clusters/{{ lookup("env","CLUSTER") }}/commands method=GET user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true'
```

Expected: `status: 200`. Continue when `json.items` is empty. If a command has
`active: true`, abort it using its numeric ID:

```bash
export CMD_ID=12345
ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/commands/{{ lookup("env","CMD_ID") }}/abort method=POST user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true status_code=200,400,404'
```

Expected: `status: 200`; `400` or `404` is acceptable when the command finished
between listing and aborting.

List services:

```bash
ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/clusters/{{ lookup("env","CLUSTER") }}/services method=GET user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true'
```

Expected for the known partial-install case: `status: 200`, an `ecs` service in
`STARTED`/`BAD_HEALTH`, and a `docker` service in `STOPPED`. Delete every
non-Docker service first, then Docker last:

```bash
export SERVICE=ecs
ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/clusters/{{ lookup("env","CLUSTER") }}/services/{{ lookup("env","SERVICE") }} method=DELETE user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true status_code=200,404'

export SERVICE=docker
ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/clusters/{{ lookup("env","CLUSTER") }}/services/{{ lookup("env","SERVICE") }} method=DELETE user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true status_code=200,404'
```

Expected: `status: 200` with the deleted service body, or `404` when it is
already absent. Run the service-list command again and require
`"items": []`. Then delete and verify the empty cluster registration:

```bash
ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/clusters/{{ lookup("env","CLUSTER") }} method=DELETE user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true status_code=200,404'

ansible localhost -i localhost, -c local \
  -m ansible.builtin.uri -e @/tmp/cm-auth.json \
  -a 'url={{ lookup("env","CM") }}/clusters/{{ lookup("env","CLUSTER") }} method=GET user={{ cm_user }} password={{ cm_pass }} force_basic_auth=true validate_certs=false return_content=true status_code=404'
```

Expected: cluster DELETE returns `200` or an already-absent `404`; the final GET
must return `status: 404`. Remove the credential file, then run automated
`ECS_CLEANUP` to execute RKE2 kill/uninstall and node-state cleanup before
reinstalling:

```bash
rm -f /tmp/cm-auth.json
unset CM CLUSTER CMD_ID SERVICE
```

#### Backend ECS node cleanup after CM returns 404

Deleting CM services and the cluster registration is not sufficient. The ECS
nodes still contain RKE2, container runtime, CNI, Longhorn, Kubernetes, and
persistent ECS storage state. The preferred cleanup is the guarded playbook:

```bash
cd ansible-playbooks
ansible-playbook -i inventory.ini 98_cleanup_cluster_services.yml \
  -e cleanup_cluster_services_scope_input=ecs \
  -e cleanup_cluster_services_execute_input=true \
  -e cleanup_cluster_services_remove_service_lib_dirs_input=true \
  -e cleanup_cluster_services_confirm_input=DELETE-CLUSTER-SERVICE-DATA
```

Expected: CM cluster lookup returns `404` and is skipped; every ECS node runs
the parcel-provided `rke2-killall.sh` twice and `rke2-uninstall.sh`; runtime
services remain inactive; ingress ports 80/443 are free; the CM agent is
restarted. Do not start ECS installation until this completes successfully.

If the playbook cannot be used, the following Ansible ad-hoc sequence mirrors
its durable backend cleanup for the repository defaults. **It permanently
deletes the listed storage paths.** Adjust the paths first if
`ecs_docker_data_path`, `ecs_lso_data_path`, or
`ecs_longhorn_data_path` were overridden.

```bash
cd ansible-playbooks
export INVENTORY=inventory.ini
export ECS_GROUP='ecs-masters:ecs-workers'
```

If the repository and inventory are not present on IPAServer, use Ansible's
inline inventory instead. List every ECS master and worker hostname or IP,
without spaces, and retain the trailing comma:

```bash
export ECS_NODES='pvcecs-master,pvcecs-worker1,pvcecs-worker2,pvcecs-worker3,pvcecs-worker4,pvcecs-worker5,pvcecs-worker6,pvcecs-worker7'
export INVENTORY="${ECS_NODES},"
export ECS_GROUP=all
```

For an environment generated with the repository's standard `pvcecs-*`
hostnames, the same list can be built from `/etc/hosts`:

```bash
export ECS_NODES="$(
  awk '$3 ~ /^pvcecs-(master|worker[0-9]+)$/ { print $3 }' /etc/hosts |
    paste -sd, -
)"
test -n "$ECS_NODES"
export INVENTORY="${ECS_NODES},"
export ECS_GROUP=all
printf 'ECS nodes: %s\n' "$ECS_NODES"
```

Add `--private-key /path/to/key` to each command if SSH does not already use
the correct key. Add `-u <ssh-user>` and retain `-b` when the current user
cannot connect directly as root.

Verify that every selected ECS host is reachable before running cleanup:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.ping
ansible "$ECS_GROUP" -i "$INVENTORY" -b \
  -m ansible.builtin.command -a 'hostname -f'
```

Expected: all eight hosts return `SUCCESS`, and the hostname command reports
`pvcecs-master` plus `pvcecs-worker1` through `pvcecs-worker7`. Do not continue
if any expected ECS node is missing or unreachable.

Refuse cleanup when any destructive target is a mount point:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.shell -a \
  'set -e; for p in /mnt/docker /ecs/local-storage /ecs/longhorn-storage /var/lib/cni /var/lib/containerd /var/lib/docker /var/lib/docker_server /var/lib/kubelet /var/lib/longhorn /var/lib/rancher /var/lib/rke2; do if findmnt --mountpoint "$p" >/dev/null 2>&1; then echo "MOUNTED:$p"; exit 1; fi; done; echo "mount preflight: clear"'
```

Expected: every host prints `mount preflight: clear`. Stop immediately if any
host prints `MOUNTED:<path>`.

Require the parcel cleanup helpers:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.shell -a \
  'set -e; test -x /opt/cloudera/parcels/ECS/bin/rke2-killall.sh; test -x /opt/cloudera/parcels/ECS/bin/rke2-uninstall.sh; echo "ECS cleanup helpers: present"'
```

Expected: every host prints `ECS cleanup helpers: present`.

Remove the ECS registry container and image before stopping the bundled Docker
runtime. Cloudera 1.5.5 documents image `registry:2.8.3`; the final command also
removes the older `registry:2` tag when present:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.shell -a \
  'set -e; d=/opt/cloudera/parcels/ECS/docker/docker; test -x "$d"; "$d" container stop registry 2>/dev/null || true; "$d" container rm -v registry 2>/dev/null || true; "$d" image rm registry:2.8.3 2>/dev/null || true; "$d" image rm registry:2 2>/dev/null || true; echo "ECS registry: removed"'
```

Expected: every host prints `ECS registry: removed`.

Stop the CM agent and all known ECS runtimes:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.shell -a \
  'set -e; systemctl stop cloudera-scm-agent; for s in rke2-server rke2-agent k3s k3s-agent containerd docker; do if systemctl list-unit-files "$s.service" --no-legend 2>/dev/null | grep -q "^$s.service"; then systemctl disable --now "$s"; fi; done'
```

Run the parcel kill helper twice, then uninstall RKE2:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b \
  -m ansible.builtin.command \
  -a '/opt/cloudera/parcels/ECS/bin/rke2-killall.sh'
ansible "$ECS_GROUP" -i "$INVENTORY" -b \
  -m ansible.builtin.command \
  -a '/opt/cloudera/parcels/ECS/bin/rke2-killall.sh'
```

Cloudera requires all NFS disks to be unmounted before RKE2 uninstall. First
list them and confirm the output contains only ECS-related mounts:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.shell -a \
  'findmnt -rn -t nfs,nfs4 -o TARGET,SOURCE,FSTYPE || true'
```

If the output is correct, unmount those NFS targets:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.shell -a \
  'set -e; findmnt -rn -t nfs,nfs4 -o TARGET | sort -r | while IFS= read -r p; do test -z "$p" || umount "$p"; done; test -z "$(findmnt -rn -t nfs,nfs4 -o TARGET)"; echo "NFS mounts: unmounted"'
```

Expected: every host prints `NFS mounts: unmounted`. Then uninstall RKE2:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b \
  -m ansible.builtin.command \
  -a '/opt/cloudera/parcels/ECS/bin/rke2-uninstall.sh'
```

Expected: every command succeeds on every ECS host. Remove only the same
allowlisted durable paths used by playbook 98:

```bash
for path in \
  /etc/rancher /etc/cni \
  /var/log/rancher /var/log/pods /var/log/containers /var/log/kube-audit \
  /run/k3s /run/rke2 /var/run/netns \
  /var/run/cloudera-scm-agent/process \
  /root/.kube /root/.helm /root/.cache/helm \
  /var/lib/cni /var/lib/containerd /var/lib/docker /var/lib/docker_server \
  /var/lib/kubelet /var/lib/longhorn /var/lib/rancher /var/lib/rke2 \
  /mnt/docker /ecs/local-storage /ecs/longhorn-storage
do
  ansible "$ECS_GROUP" -i "$INVENTORY" -b \
    -m ansible.builtin.file -a "path=$path state=absent"
done
```

Expected: each path reports `CHANGED` when present or `SUCCESS` when already
absent.

On MIG-capable GPU nodes, Cloudera 1.5.5 also requires NVIDIA CDI/runtime
cleanup. If `ecs-gpu-nodes` is not an inventory group, replace it with the
applicable ECS host pattern:

```bash
ansible 'ecs-gpu-nodes' -i "$INVENTORY" -b -m ansible.builtin.shell -a \
  'rm -rf /etc/cdi/* /var/run/cdi/* /usr/local/nvidia/toolkit; rm -f /etc/nvidia-container-runtime/config.toml; echo "MIG runtime state: removed"'
```

Skip this command when there are no MIG-capable nodes. Restore and restart the
preserved CM agent:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.systemd \
  -a 'daemon_reload=true'
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.file \
  -a 'path=/var/run/cloudera-scm-agent/process state=directory owner=cloudera-scm group=cloudera-scm mode=0755'
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.systemd \
  -a 'name=cloudera-scm-agent state=restarted enabled=true'
```

Verify runtimes remain inactive and ingress ports are released:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.shell -a \
  'set -e; for s in rke2-server rke2-agent k3s k3s-agent containerd docker; do if systemctl is-active --quiet "$s"; then echo "ACTIVE:$s"; exit 1; fi; done; echo "runtime services: inactive"'
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.shell -a \
  'listeners=$(ss -H -ltnp | grep -E ":(80|443)[[:space:]]" || true); test -z "$listeners" || { echo "$listeners"; exit 1; }; echo "ingress ports: free"'
```

Expected on every ECS node: `runtime services: inactive` and
`ingress ports: free`.

Cloudera's final uninstall steps reset all iptables tables to ACCEPT, flush
every rule, reboot every ECS host, and inspect iptables before reinstalling.
**This removes unrelated firewall policy too. Run it only on dedicated ECS
nodes after confirming that host-wide firewall reset is acceptable:**

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.shell -a \
  'set -e; for spec in "filter INPUT FORWARD OUTPUT" "raw PREROUTING OUTPUT" "mangle PREROUTING INPUT FORWARD OUTPUT POSTROUTING" "security INPUT FORWARD OUTPUT" "nat PREROUTING INPUT OUTPUT POSTROUTING"; do set -- $spec; table=$1; shift; for chain in "$@"; do iptables -t "$table" -P "$chain" ACCEPT; done; iptables -t "$table" -F; iptables -t "$table" -X; done; echo "iptables: reset"'
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.reboot \
  -a 'reboot_timeout=900'
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.command \
  -a 'iptables -L -n -v'
```

Expected: every reset prints `iptables: reset`, every node reconnects after
reboot, and `iptables -L` shows only the built-in chains with no stale ECS
rules.

After uninstall, `/opt/cloudera/parcels/ECS/bin/rke2-killall.sh` and
`rke2-uninstall.sh` may no longer exist. Do not treat that as a cleanup failure
or attempt to rerun them. A worker can also temporarily report
`ActiveState=failed` with `Loaded: not-found`: this is retained systemd history
from the old process exiting after its RKE2 data was deleted, not a running
service.

Clear that historical state and prove the backend is absent on every ECS node:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.shell -a \
  'set -e
systemctl reset-failed rke2-server rke2-agent 2>/dev/null || true
for s in rke2-server rke2-agent; do
  if systemctl is-active --quiet "$s"; then
    echo "ACTIVE:$s"
    exit 1
  fi
  fragment=$(systemctl show "$s" -p FragmentPath --value 2>/dev/null || true)
  test -z "$fragment" || { echo "UNIT:$s:$fragment"; exit 1; }
done
if ps -eo comm= | grep -qx rke2; then
  echo "PROCESS:rke2"
  exit 1
fi
for p in /var/lib/rancher/rke2 /var/lib/rke2 /run/rke2 /run/k3s; do
  test ! -e "$p" || { echo "PATH:$p"; exit 1; }
done
listeners=$(ss -H -ltnp | grep -E ":(80|443|6443|9345)[[:space:]]" || true)
test -z "$listeners" || { echo "$listeners"; exit 1; }
systemctl is-active --quiet cloudera-scm-agent
echo "ECS backend proof: absent; CM agent: active"'
```

Expected on all eight ECS nodes:

```text
ECS backend proof: absent; CM agent: active
```

Finally prove that the reboot did not restore Kubernetes, RKE2, Calico, or
Flannel iptables chains:

```bash
ansible "$ECS_GROUP" -i "$INVENTORY" -b -m ansible.builtin.shell -a \
  'stale=$(iptables-save | grep -E "KUBE-|CALI-|CNI-|RKE2|FLANNEL" || true); test -z "$stale" || { echo "$stale"; exit 1; }; echo "ECS iptables proof: clean"'
```

Expected on all eight ECS nodes: `ECS iptables proof: clean`. Then remove local
variables:

```bash
unset INVENTORY ECS_GROUP
```

For the current standard `pvcecs-*` topology, the following standalone
IPAServer commands provide the final no-inventory `ECS_INSTALL` gate:

```bash
export ECS_NODES='pvcecs-master,pvcecs-worker1,pvcecs-worker2,pvcecs-worker3,pvcecs-worker4,pvcecs-worker5,pvcecs-worker6,pvcecs-worker7'

ansible all -i "${ECS_NODES}," -u root -b \
  -m ansible.builtin.shell -a \
  'systemctl reset-failed rke2-server rke2-agent 2>/dev/null || true
for s in rke2-server rke2-agent; do
  systemctl is-active --quiet "$s" && { echo "ACTIVE:$s"; exit 1; }
  test -z "$(systemctl show "$s" -p FragmentPath --value 2>/dev/null || true)" || exit 1
done
test -z "$(ps -eo comm= | grep -x rke2 || true)"
test ! -e /var/lib/rancher/rke2
test ! -e /var/lib/rke2
systemctl is-active --quiet cloudera-scm-agent
echo "READY FOR ECS INSTALL"'

ansible all -i "${ECS_NODES}," -u root -b \
  -m ansible.builtin.shell -a \
  'stale=$(iptables-save | grep -E "KUBE-|CALI-|CNI-|RKE2|FLANNEL" || true); test -z "$stale" || { echo "$stale"; exit 1; }; echo "IPTABLES CLEAN"'
```

Run `ECS_INSTALL` only when all eight nodes print both:

```text
READY FOR ECS INSTALL
IPTABLES CLEAN
```

Source: [Cloudera 1.5.5 — Manually uninstalling Cloudera Embedded Container Service from a cluster](https://docs.cloudera.com/cdp-private-cloud-data-services/1.5.5/installation-ecs/topics/cdppvc-installation-ecs-uninstall-pvc.html).

The expanded procedure, including graceful service-stop and command polling, is
in [Manual incomplete ECS registration recovery from IPAServer](ansible-playbooks/docs/OPERATIONS_GUIDE.md#manual-incomplete-ecs-registration-recovery-from-ipaserver).

## Documentation

Choose the shortest document that matches the task:

| I want to… | Start here |
|---|---|
| Deploy on AWS for the first time | [Quick start](#quick-start-aws), then [READme.adoc](READme.adoc) |
| Run Ansible against existing hosts | [Deployment runbook](ansible-playbooks/docs/RUNBOOK.md) |
| Choose Jenkins stages for a rerun | [Jenkins copy-ready combinations](jenkins/README.md#stage-checkboxes-pipeline_stages) |
| Understand exact phase/playbook order | [Run order](ansible-playbooks/docs/RUN_ORDER.md) |
| Configure identity, versions, services, or secrets | [Configuration guide](ansible-playbooks/docs/CONFIGURATION.md) |
| Fix a failed deployment | [Operations guide](ansible-playbooks/docs/OPERATIONS_GUIDE.md) |
| Look up a variable or playbook | [Reference](ansible-playbooks/docs/REFERENCE.md) |
| Check ECS sizing or live capacity | [Capacity requirements](ansible-playbooks/docs/CAPACITY_REQUIREMENTS.md) |

| Document | Audience | Contents |
|---|---|---|
| [ansible-playbooks/config.yml](ansible-playbooks/config.yml) | **Deployment operators** | Primary editable domains, versions, services, security, repository, ECS, portal, and monitoring settings |
| [ansible-playbooks/inventory.example.ini](ansible-playbooks/inventory.example.ini) | **Ansible-only users** | Copy to `inventory.ini`, then replace the example hosts and addresses |
| [READme.adoc](READme.adoc) | **AWS users** | Terraform wrappers, `.tfvars.env`, instance groups, one-click deployment |
| [ansible-playbooks/README.md](ansible-playbooks/README.md) | **Ansible users** | Quick start, defaults, phase summary |
| [ansible-playbooks/docs/RUNBOOK.md](ansible-playbooks/docs/RUNBOOK.md) | **Operators** | Short prepare, validate, deploy, verify, and cleanup path |
| [ansible-playbooks/docs/CONFIGURATION.md](ansible-playbooks/docs/CONFIGURATION.md) | **Configuration** | Every `config.yml` option, accepted values, effects, and AD credential inputs |
| [ansible-playbooks/docs/OPERATIONS_GUIDE.md](ansible-playbooks/docs/OPERATIONS_GUIDE.md) | **Detailed operations** | Controller/network scenarios, identity, portal verification, recovery, and troubleshooting |
| [ansible-playbooks/docs/REFERENCE.md](ansible-playbooks/docs/REFERENCE.md) | **Detailed reference** | All playbooks, variables, inventory groups, DNS, repo modes, cleanup toggles |

**Start here:** use the short runbook for execution, the operations guide for
detailed procedures and troubleshooting, and the reference for variables and
playbook details.

## Default versions

Configured in `ansible-playbooks/config.yml`:

| Component | Version |
|---|---|
| Cloudera Manager | `7.13.5.0` |
| CDH (Runtime parcel) | `7.3.5` (`7.3.5.0` archive path; `cdh_parcel_os_suffix`: `auto` default) |
| Java | `21` |
| Python | `3.11` |
| PostgreSQL | `18` |

Spark is bundled in the CDH parcel for 7.3.1+ — a separate SPARK3 download is not required.

### OS notes

- **CM server** on Ubuntu 22.04/24.04: supported with `cm_repo_source: public` or `internal` (apt mirror on cldr-mngr).
- **CDH workers on Ubuntu 22.04/24.04**: parcels `...-jammy.parcel` and `...-noble.parcel` exist in archive; `cdh_parcel_os_suffix: auto` selects them from worker facts. See [CDH base cluster deployment](#cdh-base-cluster-deployment).
- **CDH workers on RHEL**: use `el8` / `el9` / `el10` (or `auto`). ARM64 workers use the matching `.aarch64le` suffix.
- **ECS (Data Services)**: see [ECS deployment](#ecs-data-services-deployment) for instance groups, variables, and `33_setup_ecs_cluster.yml`.
- **Internal mirror**: Ubuntu cldr-mngr mirrors apt `.deb` packages and CDH parcels to its local web server (`20` + `22` playbooks).

### ARM64 / AWS Graviton (optional)

Set `CPU_ARCHITECTURE=arm64` in `.tfvars.env` or `.tfvars.yaml` to target Graviton instances:

| Variable | Default | Description |
|---|---|---|
| `CPU_ARCHITECTURE` | `x86_64` | `x86_64` or `arm64` |
| `APPLY_GRAVITON_DEFAULTS` | `true` | Remap `m5`/`r5` → `m7g`/`r7g` when `arm64` |
| `AUTO_RESOLVE_ARM64_AMI` | `true` | Lookup latest RHEL 10 arm64 AMI in `AWS_REGION` |
| `ECS_DEPLOY_ON_ARM64` | `false` | ECS on ARM64 is off by default (experimental) |

```bash
# .tfvars.env example — Graviton deployment
CPU_ARCHITECTURE="arm64"
# Optional: pin ARM AMI instead of auto-resolve
# AMI_ID="ami-xxxxxxxx"
```

When `CPU_ARCHITECTURE=arm64`, ECS instance counts default to `0` unless `ECS_DEPLOY_ON_ARM64=true`. CDH parcel suffix auto-detection appends `.aarch64le` on RHEL and Ubuntu ARM workers.

## Nutanix Terraform

Provision VMs on Nutanix AHV (separate from the AWS workflow):

```bash
cd nutanix_terraform
cp terraform.tfvars.example terraform.tfvars   # edit cluster, subnet, credentials
terraform init
terraform plan
terraform apply
```

See [nutanix_terraform/README.md](nutanix_terraform/README.md).

## Repository layout

```
cdp-onprem-automation/
├── clone_and_run_terraform.sh    # AWS infra wrapper
├── clone_and_run_pvc_automation.sh
├── .tfvars.env                   # Shell-format deployment config
├── .tfvars.yaml                  # YAML-format deployment config (alternative)
├── READme.adoc                   # AWS deployment guide
├── ansible-playbooks/                 # Ansible playbooks
│   ├── README.md                 # Ansible quick start
│   ├── docs/
│   │   ├── RUNBOOK.md            # Short operator deployment path
│   │   ├── CONFIGURATION.md      # Config options and credential inputs
│   │   ├── OPERATIONS_GUIDE.md   # Detailed operations and troubleshooting
│   │   └── REFERENCE.md          # Variables, playbooks, inventory
│   ├── config.yml                # Operator-managed deployment settings
│   ├── group_vars/all.yml        # Stable defaults and derived variables
│   ├── inventory.example.ini     # Ansible-only inventory template
│   └── inventory.ini             # Active/generated host inventory
├── terraform-code/                 # AWS EC2 Terraform
└── nutanix_terraform/              # Nutanix VM Terraform
```

## Ansible phases (summary)

| Phase | Playbooks | Description |
|---|---|---|
| Prerequisites | `00`–`09` | SSH, hostname, packages, OS tuning |
| Identity & DNS | `00_detect`, `10`–`15` | FreeIPA or AD (auto-detected), DNS, wildcard `*.apps` |
| Cloudera Manager | `20`–`30` | Repos, PostgreSQL, CM install, Auto-TLS, Kerberos, LDAP |
| CMS & base cluster | `24`, `26` | Management Service, CDH base cluster (HDFS/YARN/ZK) |
| ECS (Data Services) | `33` | Experience cluster on `ecs-masters` / `ecs-workers` (skipped when groups empty) |
| Cleanup | `99` | Toggle-driven teardown (base cluster, ECS, CMS, CM) |

```bash
cd ansible-playbooks
ansible-galaxy collection install -r requirements.yml
ansible-playbook -i inventory.ini detect_identity.yml
DEPLOY_PHASE=all ./pvc_setup.sh

# Dry run (preview changes, no apply)
DRY_RUN=true DEPLOY_PHASE=1 ./pvc_setup.sh
```

## Key features

- **Identity auto-detection** — FreeIPA when `[ipaserver]` is in inventory; AD when only `ad_kdc_host` is set
- **CM repo modes** — `cm_repo_source: public` (archive.cloudera.com/p/) or `internal` (local mirror on cldr-mngr)
- **OS-independent playbooks** — RHEL and Ubuntu via `os_vars` map
- **Persistent DNS** — netplan (Ubuntu) or resolv.conf; AWS vs bare-metal auto-detection
- **Safe cleanup** — `99_cleanup.yml` with explicit confirmation and per-component toggles
- **Dry run** — `DRY_RUN=true` for Ansible (`--check --diff`) or Terraform (plan only)

## Authors

- Kuldeep Sahu — ksahu@cloudera.com
- Yash Gulati — ygulati@cloudera.com

## Jenkins CI/CD

Declarative **`Jenkinsfile`** with **checkbox stage selection**, input validation, and `REFRESH_JENKINSFILE=YES` to reload parameters after changes.

**Stage checkboxes (`PIPELINE_STAGES`):** `VALIDATE`, `TERRAFORM`, `PREREQS`, `PORTAL`, `MONITORING`, `IDENTITY`, `CM_INSTALL`, `CM_TLS_KRB_LDAP`, `CDH_INSTALL`, `ECS_INSTALL` — selection is exact and deduplicated; MONITORING adds only its required PORTAL foundation; `CDH_INSTALL` is the only base-cluster deployment stage.

**Validation checkboxes (`VALIDATION_CHECKS`):** `TOOLS`, `AWS_CREDS`, `TFVARS`, `ANSIBLE_SYNTAX`, `INVENTORY`, `EMAIL_FORMAT`.

Requires the [Extended Choice Parameter](https://plugins.jenkins.io/extended-choice-parameter/) plugin. See [jenkins/README.md](jenkins/README.md) for setup, examples, and tfvars UI overrides.

## Troubleshooting — UI / dry run not showing

You need a **recent git checkout** (commit `979b503` or later). From your clone:

```bash
cd /Users/ksahu/cdp-onprem-automation   # or your clone path
git pull origin main
test -f scripts/lib/ui.sh && echo "UI OK" || echo "OLD CODE — pull again"
git rev-parse --short HEAD              # should be 979b503 or newer
```

**Where to run:**

| Entry point | Command |
|---|---|
| Repo root (recommended) | `./clone_and_run_pvc_automation.sh` or `DRY_RUN=true ./clone_and_run_terraform.sh` |
| Ansible only | `cd ansible-playbooks && DRY_RUN=true DEPLOY_PHASE=1 ./pvc_setup.sh` |
| Deployment dir (wget wrappers) | Put `.tfvars` next to wrapper; wrapper re-execs into `cdp-onprem-automation/` after clone |

**Dry run:**

```bash
DRY_RUN=true DEPLOY_PHASE=1 ./clone_and_run_pvc_automation.sh
./clone_and_run_pvc_automation.sh --dry-run --help
DRY_RUN=true ./clone_and_run_terraform.sh
```

Running `ansible-playbook` directly **bypasses** the wrapper UI. Use `./pvc_setup.sh` or the top-level wrappers.
