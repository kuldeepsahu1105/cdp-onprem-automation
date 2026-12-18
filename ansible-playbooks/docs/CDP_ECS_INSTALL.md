# ECS (Experience Cluster) install

Playbook `33_setup_ecs_cluster.yml` provisions Cloudera Data Services on `ecs-masters` / `ecs-workers` after the CDH base cluster (`31_setup_base_cluster.yml`) and CM agents are in place.

The flow follows the phased pattern in [Cloudera Labs reference playbooks](https://github.com/cloudera-labs) (cluster shell → hosts → parcel → services → host templates → control plane → start). This repo targets **`cloudera.cluster` v4.4.0**, which has no `control_plane` or `host_template` modules (those appear in collection v5). Control plane installation uses `cloudera.cluster.cm_resource` (`installEmbeddedControlPlane`); host templates use CM REST via the same module.

## Prerequisites

| Requirement | Variable / group |
|-------------|------------------|
| Base cluster | `cdh_basecluster_name` |
| ECS nodes in inventory | `ecs-masters`, `ecs-workers` (`ecs_cluster_master_group`, `ecs_cluster_worker_group`) |
| Parcel repo | `ecs_parcel_repo_url` merged via `configure_cm_parcel_repo_api.yml` |
| CM API auth | `resolve_cm_cluster_module_endpoint.yml` (HTTPS when Auto-TLS) |

## Phased steps (new cluster)

1. **Cluster shell** — `cloudera.cluster.cluster` `state: present`, `type: EXPERIENCE_CLUSTER`, `cluster_version` from `ecs_parcel_version` or CM discovery.
2. **Hosts** — `cloudera.cluster.host` `state: attached` for master and workers (FQDN = `cldr_hostname.cluster_domain`).
3. **Parcel** — `cloudera.cluster.parcel` `state: activated` for product `ECS`.
4. **Services** — `cloudera.cluster.service` + `service_config` for `docker` and `ecs` (credentials in a separate `service_config` task with `no_log`).
   Boolean CM parameters such as `external_registry_enabled` are sent and
   verified as lowercase strings because `cloudera.cluster` v4.4 otherwise
   serializes Python booleans as invalid `True`/`False` values.
5. **Host templates** — `common_tasks/ecs_apply_host_templates.yml`
   (`ECSMaster`, `ECSWorker`) through the v4-compatible CM API, applied with
   `startRoles=false`.
6. **Control plane submission/adoption** — `common_tasks/ecs_install_control_plane.yml` submits First Run or adopts its durable `/controlPlanes` record without blocking on completion.
7. **CoreDNS before and during First Run** — reapply the managed resolver on
   every ECS host before control-plane installation because the stock RKE2
   CoreDNS chart forwards through `/etc/resolv.conf`, matching the November 1
   and November 2 install flow. After the Kubernetes API reports ready and the
   CoreDNS ConfigMap exists, confirm the same authoritative forwarder, replace
   the `/etc/resolv.conf` upstream, omit the ineffective `policy sequential`
   block, and restart CoreDNS only when changed. The live bootstrap path does not
   require a pod to reach the upstream before mutation because pod DNS is the
   dependency being repaired; the exact applied CoreDNS forward stanza is
   verified before First Run waiting continues. Waiting for the API, rather
   than only the `kubectl` binary, keeps fresh installs from touching CoreDNS
   before the embedded control plane is listening.
   As soon as the ECS-provided client and kubeconfig exist, the active First
   Run path exposes `/usr/bin/kubectl`, configures operator kubeconfigs, and
   installs `k9s` as `/usr/bin/k9s`. Operator tools are therefore available
   even when the later CM First Run command fails.
   The default path preserves the proven October 31/November 1 behavior and
   does not mutate node-local DNS.
   `ecs_coredns_extended_verification_enabled=true` optionally enables that
   later diagnostic reconciliation.
   This repository intentionally differs from the shared reference because
   runtime ECS environment creation could not resolve the CM hostname through
   RKE2's `/etc/resolv.conf` forwarding.

On rerun, playbook 33 enters the phased recovery path only when the required
`docker` or `ecs` service is missing or not `STARTED`. Healthy clusters skip
service-secret and host-template reconciliation. Cached automation API
credentials are loaded before IAM bootstrap, so an existing cache also skips
temporary profile creation and access-key generation.
An active CM cluster command also forces the phased path even when both
services already report `STARTED`. When CM already has a matching
`/controlPlanes` record, reruns refresh the active command list, wait for every
exact command ID, then require adopted service convergence before allowing a
cluster start. This prevents a competing start while embedded First Run is
still active.
8. **First Run completion** — wait for the submitted CM command, or for every service in an adopted installation to reach `STARTED`, only after CoreDNS is repaired.
9. **Start** — `cloudera.cluster.cluster` `state: started`.
10. **Operator CLI** — expose the RKE2 `kubectl` binary, copy a user-owned kubeconfig for `root` and the SSH user, install checksum-verified `k9s`, and verify that each user can list Kubernetes nodes.
11. **Radar and OpenCost** — install pinned official charts, reuse the existing `infra-prometheus` backend, require OpenCost cost metrics, and configure Radar with read-only RBAC, disabled exec/write/MCP capabilities, persistent timeline storage, and authenticated ingress. Portal refresh publishes an authenticated HTTPS link.

If the cluster already exists (`GET` returns 200), only **start** runs, then console wait and optional IAM access-key provisioning.

## Key variables

| Variable | Purpose |
|----------|---------|
| `ecs_cluster_name` | CM cluster name (default `ECS-Cluster`) |
| `ecs_app_domain` | ECS `app_domain` / console DNS base (default `apps.<cluster_domain>`) |
| `ecs_pvc_ds_version` / `ecs_parcel_repo_url` | CDS private repo and parcel URL |
| `ecs_console_admin_password` | UMS bootstrap admin for embedded control plane (complexity rules enforced) |
| `ecs_deploy_enabled` | `auto` \| `true` \| `false` |
| `ecs_deploy_on_arm64` | Default `false`; set true for Graviton ECS |
| `ecs_radar_enabled` | Install Radar during playbook 33; playbook 38 reconciles Radar independently |
| `ecs_opencost_enabled` | Install OpenCost for Radar Cost Insights using the existing `infra-prometheus` stack |
| `ecs_radar_prometheus_url` | Optional explicit Prometheus URL; blank uses OpenCost's in-cluster Prometheus backend when OpenCost is enabled |

## Radar Kubernetes dashboard

Radar is not a Grafana dashboard. It is an in-cluster Kubernetes operations UI
deployed from the official `skyhook/radar` Helm chart. The default automation:

- grants read-only Kubernetes visibility and pod-log access;
- denies Secret browsing, Helm writes, pod exec, port-forward, self-upgrade,
  usage reporting, and MCP;
- persists a seven-day timeline on a `1Gi` PVC;
- protects the direct `radar.<ecs_app_domain>` ingress with the portal Basic
  Auth credentials;
- installs OpenCost `2.5.36` without its UI, MCP server, or bundled Prometheus;
- discovers the live Prometheus Operator ServiceMonitor selector, labels the
  OpenCost ServiceMonitor accordingly, and waits for
  `node_total_hourly_cost` before completing;
- publishes an authenticated Caddy HTTPS vhost after portal refresh.

Reconcile Radar without rerunning ECS installation:

```bash
cd ansible-playbooks
ansible-playbook -i inventory.ini 38_setup_ecs_radar.yml
ansible-playbook -i inventory.ini 35_refresh_deployment_portal.yml
```

If the portal proxy is disabled, use:

```bash
kubectl -n radar port-forward service/radar 9280:9280
```

## Data services (CDE / CDW / CAI)

`34_setup_ecs_data_services.yml` runs after ECS when `ecs_data_services_deploy_enabled` is true. Reference playbooks use `cloudera.cloud.*` modules and Caddy on `reverse_proxy`; stubs live under `common_tasks/ecs_data_service_*.yml` for incremental alignment with Labs.

## Collection v5

For `control_plane` and `host_template` modules plus cm-client v57, see `docs/CLOUDERA_CLUSTER_V5_MIGRATION.md` (spike branch; not used in Jenkins today).
