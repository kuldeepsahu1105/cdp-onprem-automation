# Ansible Playbooks — Cloudera Private Cloud

Automation for deploying and cleaning up Cloudera Private Cloud on **RHEL** and **Ubuntu**.

## Table of contents

- [Quick start](#quick-start)
- [Documentation](#documentation)
- [ECS capacity report](#ecs-capacity-report)
- [OS and repository support](#os-and-repository-support)
- [Configuration](#configuration)
- [Phases](#phases-summary)

## Quick start

```bash
cd ansible-playbooks
vi config.yml
# Complete docs/CONFIGURATION.md's operator checklist; keep secrets outside Git.
./run-playbook.sh detect_identity.yml    # or: ansible-playbook … (imports ensure_collections.yml)
DEPLOY_PHASE=all ./pvc_setup.sh             # or repo clone_and_run_pvc_automation.sh
```

For an **Ansible-only deployment without Terraform**, start from the included
inventory template:

```bash
cp inventory.example.ini inventory.ini
vi inventory.ini
vi config.yml
ansible all -i inventory.ini -m ping -e @config.yml
# Follow docs/RUNBOOK.md for the correct AWS or bare-metal deployment sequence.
```

Use `ansible_host` for the controller-reachable address, `private_ip` for
cluster traffic, and optional `public_ip` for public portal links. Deployment
playbooks load `config.yml` automatically. Add `-e @config.yml` to direct
ad-hoc `ansible` commands that need deployment variables.
Set the matching SSH key with `--private-key /secure/path/key` for direct
commands. Before running, complete the
[file/parameter checklist](docs/CONFIGURATION.md#operator-editing-checklist),
including identity/domain, host addresses, versions, enabled services and
protected secrets. Terraform-generated inventory is read-only to operators;
only the copied Ansible-only inventory is manually edited.
For bare metal, do not use the AWS `all` phase: follow the runbook's explicit
identity/phase sequence to avoid EC2 helper playbooks.

Supported execution paths:

| Controller | Managed nodes | Mode |
|---|---|---|
| macOS | RHEL or Ubuntu | Remote |
| Ubuntu or RHEL | RHEL or Ubuntu | Remote |
| IPAServer | RHEL or Ubuntu | Local/in-VPC |
| Jenkins agent | RHEL or Ubuntu | Remote or in-VPC |

For the shortest deployment sequence and cleanup path, see the runbook below.

## Documentation

| Document | Purpose |
|---|---|
| [docs/RUNBOOK.md](docs/RUNBOOK.md) | **Quick runbook** — prepare, validate, deploy, verify, and clean up |
| [docs/CONFIGURATION.md](docs/CONFIGURATION.md) | **Configuration guide** — every `config.yml` option, accepted values, effects, and credential inputs |
| [docs/OPERATIONS_GUIDE.md](docs/OPERATIONS_GUIDE.md) | **Detailed operations** — controller/network scenarios, FreeIPA/AD, portal verification, recovery, and troubleshooting |
| [docs/RUN_ORDER.md](docs/RUN_ORDER.md) | **Run order** — Jenkins / `pvc_setup.sh` sequence and paired `34_*` / `35_*` entry points |
| [docs/REFERENCE.md](docs/REFERENCE.md) | **Detailed reference** — every playbook, variable, inventory group, DNS behavior, repo modes, cleanup toggles |
| [docs/CAPACITY_REQUIREMENTS.md](docs/CAPACITY_REQUIREMENTS.md) | **Capacity report** — configured infrastructure and per-component Data Service sizing |

## ECS capacity report

[`report_ecs_capacity.sh`](report_ecs_capacity.sh) is a standalone, read-only
reporter for any ECS master or workstation whose current `kubectl` context can
read the cluster. It requires `kubectl` and `jq`.

```bash
cd ansible-playbooks
./report_ecs_capacity.sh --output /tmp/ecs-capacity.md

# Include detailed data only for selected warehouse namespaces.
./report_ecs_capacity.sh \
  --namespace compute-hive-vw \
  --namespace impala-impala-vw \
  --namespace trino-trino-vw \
  --output /tmp/cdw-capacity.md
```

The generated file is not stored automatically in the repository. View the
selected output path with `less`, copy it to a workstation, or attach it to an
operational record. For static requirements and command details, use
[`docs/CAPACITY_REQUIREMENTS.md`](docs/CAPACITY_REQUIREMENTS.md).

## OS and repository support

| Component | RHEL 8/9/10 | Ubuntu 22.04/24.04 |
|---|---|---|
| Prerequisites (`00`–`09`) | Yes | Yes |
| CM install (`24_start_cm`) | Yes | Yes |
| Public CM repo | Yes | Yes |
| Internal CM mirror | RPM + createrepo | apt `.deb` mirror |
| CDH parcels / base cluster | `el8` / `el9` / `el10` | `jammy` / `noble` |

## Configuration

Edit [`config.yml`](config.yml) for deployment-specific values such as domains,
product versions, services, parcel/CSD overrides, ECS, and portal settings.
[`group_vars/all.yml`](group_vars/all.yml) contains stable defaults, derived
values, compatibility aliases, and OS package maps; it normally does not need
editing. Jenkins and command-line extra vars take precedence over both files.
From this directory use `vi config.yml` (and `vi inventory.ini` only for an
operator-owned inventory). Press `i` to edit, `Esc` then `:wq` + Enter to
save/quit, or `:q!` + Enter to discard unsaved edits.

Keep passwords out of Git and provide them through Ansible Vault, Jenkins
credentials, or an extra-vars file:

```bash
ansible-playbook -i inventory.ini 31_setup_base_cluster.yml \
  -e @secrets.yml
```

### Main defaults

| Variable | Default | Notes |
|---|---|---|
| `cm_version` | `7.13.5.0` | Cloudera Manager |
| `cdh_version` | `7.3.5` | CDH Runtime release; archive path normalizes to `7.3.5.0` |
| `cdh_parcel_os_suffix` | `auto` | `noble`, `jammy`, `el8`, `el9`, `el10`, or `auto` from worker OS |
| `java_version` | `21` | OpenJDK |
| `python_version` | `3.11` | System Python |
| `postgresql_version` | `18` | Configured deployment version; overrides stable defaults |
| `identity_provider` | `auto` | FreeIPA if `[ipaserver]` in inventory; AD if `ad_kdc_host` set |
| `cm_repo_source` | `public` | `public` = archive.cloudera.com/p/; `internal` = local mirror on cldr-mngr |
| `deployment_environment` | `auto` | AWS vs bare-metal DNS behavior |
| `ecs_deploy_enabled` | `auto` | Deploy ECS when `[ecs-masters]` / `[ecs-workers]` exist in inventory |
| `ecs_pvc_ds_version` | `1.5.5-h40000` | CDS repo tag (CDS 1.5.5) |
| `ecs_cluster_name` | `<deployment_name_prefix>-ecs-cluster` | ECS cluster name in Cloudera Manager (`ecs-cluster` when the prefix is empty); reruns adopt legacy `ECS-Cluster` |

Spark is bundled in the CDH parcel for `>= 7.3.1` — separate SPARK3 download is skipped automatically. See [REFERENCE.md — Spark parcel](docs/REFERENCE.md#cmcdh-repository-source).

## Phases (summary)

| Goal | Playbooks | Local entry point | Jenkins stage |
|---|---|---|---|
| Prerequisites | `00`–`09` | `DEPLOY_PHASE=1 ./pvc_setup.sh` | `PREREQS` |
| Portal foundation | `10` | `DEPLOY_PHASE=portal ./pvc_setup.sh` | `PORTAL` |
| Identity and DNS | `11` router → `12`–`19` | `DEPLOY_PHASE=2 ./pvc_setup.sh` | `IDENTITY` |
| PostgreSQL and CM | `20`–`26` | `DEPLOY_PHASE=3 ./pvc_setup.sh` | `CM_INSTALL` |
| CM TLS, CMS, LDAP, Kerberos | `27`–`30` | `DEPLOY_PHASE=cm_tls ./pvc_setup.sh` | `CM_TLS_KRB_LDAP` |
| CDP Base cluster | `31` | `DEPLOY_PHASE=cdh ./pvc_setup.sh` | `CDH_INSTALL` |
| Monitoring | `32` | `DEPLOY_PHASE=monitoring ./pvc_setup.sh` | `MONITORING` |
| ECS cluster | `33` | `DEPLOY_PHASE=ecs ./pvc_setup.sh` | `ECS_INSTALL` |
| ECS post-install | `34_setup_ecs_post_install.yml` | `DEPLOY_PHASE=ecs_post_install ./pvc_setup.sh` | `ECS_POST_INSTALL_TASKS` |
| ECS Data Services | `34_setup_ecs_data_services.yml` | `DEPLOY_PHASE=dataservices ./pvc_setup.sh` | `ECS_DATA_SERVICES` |
| Portal refresh | `35_refresh_deployment_portal.yml` | `DEPLOY_PHASE=portal_refresh ./pvc_setup.sh` | select `PORTAL` for normal Jenkins refresh |
| Cleanup | `99` | `ansible-playbook -i inventory.ini 99_cleanup.yml` | `DESTROY_STACK` with cleanup enabled |

**Dry run:** `DRY_RUN=true ./pvc_setup.sh` or `./pvc_setup.sh --dry-run` runs
Ansible with `--check --diff`; this can contact hosts, execute tasks explicitly
outside check mode, and expose secrets in diffs. Prefer the
[static pre-run checks](docs/CONFIGURATION.md#pre-run-checks-in-order) first.
Terraform wrapper: `DRY_RUN=true ./clone_and_run_terraform.sh` is plan-only,
but may install tools, update the checkout and initialize/reconcile state.

See [docs/RUNBOOK.md](docs/RUNBOOK.md) for the operator quick path,
[docs/OPERATIONS_GUIDE.md](docs/OPERATIONS_GUIDE.md) for detailed procedures,
and [docs/REFERENCE.md](docs/REFERENCE.md) for playbook and variable details.
