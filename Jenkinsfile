// Jenkinsfile parameters v2026-11-24.1 — bump when stage checkboxes or param help text changes (then REFRESH_JENKINSFILE=YES).
pipeline {
  agent any

  parameters {
    choice(
      name: 'REFRESH_JENKINSFILE',
      choices: ['NO', 'YES'],
      description: 'Reload parameters from this Jenkinsfile and exit. Use once after parameter changes, then reopen Build with Parameters.'
    )
    extendedChoice(
      name: 'PIPELINE_STAGES',
      type: 'PT_CHECKBOX',
      value: 'VALIDATE,TERRAFORM,ECS_CLEANUP,PREREQS,PORTAL,MONITORING,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL,ECS_INSTALL,ECS_POST_INSTALL_TASKS,ECS_DATA_SERVICES,STARTSTOP_AUTOMATION,DESTROY_STACK',
      defaultValue: 'VALIDATE,TERRAFORM,PORTAL,STARTSTOP_AUTOMATION',
      multiSelectDelimiter: ',',
      visibleItemCount: 16,
      quoteValue: false,
      description: '''Select one or more stages; they always run in the fixed pipeline order.
See PIPELINE_STAGES_REFERENCE below for copy-ready combinations, dependencies, stage details, and teardown guidance.''',
      descriptionPropertyValue: '''VALIDATE — standard prerequisite checks,TERRAFORM — EC2/VPC/SG/EIP + inventory,ECS_CLEANUP — destructive ECS-only rebuild preserving IPA/CM/base,PREREQS — Ansible 01-09,PORTAL — portal/Caddy foundation (10),MONITORING — immediately after PORTAL: Grafana/Prometheus/exporters (32),IDENTITY — FreeIPA/AD phase 2,CM_INSTALL — CM server phase 3,CM_TLS_KRB_LDAP — 27→28→29→30 Auto-TLS/CMS/LDAP/Kerberos,CDH_INSTALL — base cluster (31),ECS_INSTALL — install/CoreDNS/healthy console (33),ECS_POST_INSTALL_TASKS — API credentials/IAM/LDAP/portal after health,ECS_DATA_SERVICES — data services only (34),STARTSTOP_AUTOMATION — deploy EC2 start/stop helper on ipaserver,DESTROY_STACK — terraform destroy or DRY_RUN plan''',
      javascript: '''
(function resizePipelineStagesReference(attempt) {
  var marker = document.evaluate(
    "//input[@name='name' and @value='PIPELINE_STAGES_REFERENCE']/following::textarea[@name='value'][1]",
    document,
    null,
    XPathResult.FIRST_ORDERED_NODE_TYPE,
    null
  ).singleNodeValue;
  if (!marker && attempt < 20) {
    window.setTimeout(function () {
      resizePipelineStagesReference(attempt + 1);
    }, 100);
    return;
  }
  if (marker) {
    marker.style.width = '32rem';
    marker.style.maxWidth = '100%';
    marker.style.height = '14rem';
    marker.style.minHeight = '10rem';
    marker.style.overflow = 'auto';
    marker.style.resize = 'both';
  }
})(0);
'''
    )
    string(name: 'ENVIRONMENT', defaultValue: 'development', description: 'Deployment name prefix + Terraform workspace (overrides tfvars when set)')
    text(
      name: 'PIPELINE_STAGES_REFERENCE',
      defaultValue: '''PIPELINE_STAGES — reference (edit optional; default is documentation)

COPY-READY COMBINATIONS
Copy only the comma-separated line below the required goal. Stages always execute in the fixed order.

ALL SELECTABLE STAGES (reference; destructive and deployment stages should be selected intentionally):
VALIDATE,TERRAFORM,ECS_CLEANUP,PREREQS,PORTAL,MONITORING,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL,ECS_INSTALL,ECS_POST_INSTALL_TASKS,ECS_DATA_SERVICES,STARTSTOP_AUTOMATION,DESTROY_STACK

Validation only:
VALIDATE

Provision infrastructure only:
VALIDATE,TERRAFORM

Greenfield through Cloudera Manager:
VALIDATE,TERRAFORM,PREREQS,PORTAL,MONITORING,IDENTITY,CM_INSTALL

Greenfield CDH base cluster:
VALIDATE,TERRAFORM,PREREQS,PORTAL,MONITORING,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL

Greenfield CDH plus monitoring:
VALIDATE,TERRAFORM,PREREQS,PORTAL,MONITORING,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL

Full stack through ECS:
VALIDATE,TERRAFORM,PREREQS,PORTAL,MONITORING,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL,ECS_INSTALL,ECS_POST_INSTALL_TASKS

Full stack through selected ECS Data Services:
VALIDATE,TERRAFORM,PREREQS,PORTAL,MONITORING,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL,ECS_INSTALL,ECS_POST_INSTALL_TASKS,ECS_DATA_SERVICES

Existing hosts — configure through Cloudera Manager (requires a valid inventory):
VALIDATE,PREREQS,PORTAL,MONITORING,IDENTITY,CM_INSTALL

Existing CM — apply Auto-TLS, CMS, LDAP, and Kerberos:
VALIDATE,CM_TLS_KRB_LDAP

Existing secured CM — install the CDH base cluster:
VALIDATE,CDH_INSTALL

Existing CDH cluster — install monitoring:
VALIDATE,PORTAL,MONITORING

Existing CDH cluster — install ECS:
VALIDATE,ECS_INSTALL,ECS_POST_INSTALL_TASKS

Failed or partial ECS First Run — clean ECS only, repair identity policy, and reinstall:
VALIDATE,ECS_CLEANUP,IDENTITY,CM_TLS_KRB_LDAP,ECS_INSTALL,ECS_POST_INSTALL_TASKS

Existing ECS cluster — reconcile console health, IAM/LDAP, credentials, CoreDNS, and portal:
VALIDATE,ECS_POST_INSTALL_TASKS

Existing ECS cluster — install or update data services only:
VALIDATE,ECS_DATA_SERVICES

Install or update the EC2 start/stop helper:
VALIDATE,STARTSTOP_AUTOMATION

Optional tail stages (append when needed): ECS_POST_INSTALL_TASKS, ECS_DATA_SERVICES, STARTSTOP_AUTOMATION, DESTROY_STACK
Job defaults (lighter): VALIDATE,TERRAFORM,PORTAL,STARTSTOP_AUTOMATION

Teardown — check PIPELINE_STAGES checkbox DESTROY_STACK, then:
  Apply destroy:  DESTROY_STACK
  Destroy plan only (no apply):  DESTROY_STACK  +  DRY_RUN=true
  Optional: CLEANUP_BEFORE_DESTROY=true runs ansible-playbooks/99_cleanup.yml before terraform destroy

Run order: VALIDATE → TERRAFORM → ECS_CLEANUP → PREREQS → PORTAL → MONITORING → IDENTITY → CM_INSTALL → CM_TLS_KRB_LDAP → CDH_INSTALL → ECS_INSTALL → ECS_POST_INSTALL_TASKS → ECS_DATA_SERVICES → STARTSTOP_AUTOMATION → DESTROY_STACK

| Checkbox | What runs |
| VALIDATE | validate-prereqs.sh — standard tool, AWS, tfvars, Ansible syntax, and inventory checks |
| TERRAFORM | run-terraform.sh — plan/apply; writes inventory.ini + PEM |
| ECS_CLEANUP | Destructive ECS-only service rebuild (98); preserves IPA, CM, base, PostgreSQL, parcels, and CSDs; requires ECS_CLEANUP_CONFIRM |
| PREREQS | Ansible phase 1 (playbooks 01–09) |
| PORTAL | Deployment portal/Caddy foundation (10); select MONITORING separately when required |
| IDENTITY | Ansible phase 2 — FreeIPA or AD |
| CM_INSTALL | Ansible phase 3 — CM repos, Postgres, CM server |
| CM_TLS_KRB_LDAP | Auto-TLS, CMS, LDAP, Kerberos (27→28→29→30) |
| CDH_INSTALL | CDH base cluster (31_setup_base_cluster.yml) |
| MONITORING | Monitoring stack and exporter enrollment (32); runs immediately after PORTAL; MONITORING_STACK_ENABLED |
| ECS_INSTALL | ECS cluster installation/reconciliation (33), including CoreDNS; succeeds only after the Management Console is healthy |
| ECS_POST_INSTALL_TASKS | Recheck console health, then automation machine user/key, IAM/LDAP role assignments, and portal refresh |
| ECS_DATA_SERVICES | Data services only (34); requires an existing healthy ECS cluster |
| STARTSTOP_AUTOMATION | run-ec2-startstop-automation.sh — deploy/update the helper on ipaserver (36); running operations remains disabled in this job |
| DESTROY_STACK | run-destroy-stack.sh — optional 99_cleanup (CLEANUP_BEFORE_DESTROY) then terraform destroy for this ENVIRONMENT workspace. Selecting this stage confirms destroy; DRY_RUN produces a plan only. |

Destroy behavior:
  Selecting DESTROY_STACK confirms terraform destroy for the selected ENVIRONMENT workspace.
  DRY_RUN=true — terraform destroy plan only (no apply).
  CLEANUP_BEFORE_DESTROY — run ansible-playbooks/99_cleanup.yml before destroy when enabled.

Examples:
  New job defaults: VALIDATE,TERRAFORM,PORTAL,STARTSTOP_AUTOMATION (ECS_INSTALL and CDH_INSTALL unchecked; ECS_DATA_SERVICES_DEPLOY_ENABLED=false)
  Base cluster: PREREQS,PORTAL,MONITORING,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL (+ VALIDATE,TERRAFORM when provisioning VMs; uncheck MONITORING_STACK_ENABLED to omit monitoring)

Details: jenkins/README.md
''',
      description: 'Stage guide (multiline text — always visible on Build with Parameters). Editing this field does not change what runs; use PIPELINE_STAGES checkboxes.'
    )
    // Hidden advanced input: VALIDATION_CHECKS uses defaultValidationChecks().
    booleanParam(name: 'DRY_RUN', defaultValue: false, description: 'Terraform plan only / Ansible --check --diff (no apply). With DESTROY_STACK: terraform destroy plan only.')
    booleanParam(name: 'CLEANUP_BEFORE_DESTROY', defaultValue: false, description: 'When DESTROY_STACK is selected: run ansible-playbooks/99_cleanup.yml (cleanup_e2e) before terraform destroy.')
    choice(
      name: 'ECS_CLEANUP_CONFIRM',
      choices: ['NO', 'DELETE-ECS-CLUSTER-DATA'],
      description: 'Required only with ECS_CLEANUP. Confirms deletion of the ECS CM registration, RKE2 state, configured ECS storage, and allowlisted ECS /var/lib directories. IPA, CM, base cluster, PostgreSQL, parcels, and CSDs are preserved.'
    )
    // Hidden advanced inputs: operation=describe, groups empty, confirmation=false, run-script=false.
    booleanParam(
      name: 'EC2_STARTSTOP_DEPLOY_SCRIPT',
      defaultValue: true,
      description: 'STARTSTOP_AUTOMATION: install/update /root/{prefix}_cldr_ec2_strt_stp.sh on ipaserver. Running start/stop operations from this job is disabled.'
    )
    booleanParam(name: 'USE_CREDENTIALS_USER_AWS', defaultValue: true, description: 'Use CREDENTIALS_USER ~/.aws credentials (default on — uncheck to use EC2 instance IAM role via IMDS)')
    string(name: 'CREDENTIALS_USER', defaultValue: 'holautosa', description: 'OS user whose ~/.aws and ~/.ssh credentials to use (read-only; files not modified)')
    choice(
      name: 'VPC_MODE',
      choices: ['USE_DEFAULT', 'CREATE_NEW'],
      description: '''Terraform VPC (TERRAFORM stage). USE_DEFAULT: create_vpc=false — use account default VPC and its subnets (needs a default VPC in the region). CREATE_NEW: create_vpc=true — new VPC from VPC_NAME/CIDR/AZ/subnet fields below.

Works with any SG_MODE. CREATE_NEW VPC + USE_EXISTING SG only if that SG already exists in that VPC (sg-id or name); greenfield = CREATE_NEW for both.'''
    )
    choice(
      name: 'SG_MODE',
      choices: ['CREATE_NEW', 'USE_EXISTING'],
      description: '''Terraform security group (TERRAFORM stage). USE_EXISTING: create_new_sg=false — attach SG by EXISTING_SG_NAME (sg-id or name in the target VPC; default {ENVIRONMENT}-pvc_cluster_sg); Terraform does not change its rules — edit in AWS. CREATE_NEW: create_new_sg=true — Terraform creates SG in the target VPC; ingress via ALLOW_ALL + ALLOWED_CIDRS (all protocols/ports).

Target VPC = default VPC when VPC_MODE=USE_DEFAULT, or the new VPC when VPC_MODE=CREATE_NEW. CREATE_NEW is the safe greenfield default. Select USE_EXISTING only when the named SG already exists in the target VPC.'''
    )
    booleanParam(
      name: 'CREATE_EIP',
      defaultValue: true,
      description: 'TERRAFORM: create_eip=true — allocate Elastic IP and associate with cldr-mngr (independent of VPC_MODE/SG_MODE). Name tag: CLDR_EIP_NAME (empty = {ENVIRONMENT}-cldr-mngr-eip). Uncheck to use instance public IP only.'
    )
    string(name: 'VPC_NAME', defaultValue: '', description: 'CREATE_NEW VPC: name (empty = {ENVIRONMENT}-cldr-vpc)')
    string(name: 'VPC_CIDR_BLOCK', defaultValue: '172.16.0.0/16', description: 'CREATE_NEW VPC: CIDR block')
    string(name: 'VPC_AZS', defaultValue: '["ap-southeast-1a","ap-southeast-1b"]', description: 'CREATE_NEW VPC: JSON AZ list')
    string(name: 'VPC_PUBLIC_SUBNETS_CIDR', defaultValue: '["172.16.0.0/24"]', description: 'CREATE_NEW VPC: JSON public subnet CIDRs')
    string(name: 'VPC_PRIVATE_SUBNETS_CIDR', defaultValue: '[]', description: 'CREATE_NEW VPC: JSON private subnet CIDRs')
    booleanParam(name: 'ENABLE_NAT_GATEWAY', defaultValue: false, description: 'CREATE_NEW VPC: enable NAT gateway')
    booleanParam(name: 'ENABLE_VPN_GATEWAY', defaultValue: false, description: 'CREATE_NEW VPC: enable VPN gateway')
    string(name: 'EXISTING_SG_NAME', defaultValue: '', description: 'Required when SG_MODE=USE_EXISTING: existing sg-id or exact SG name in the target VPC')
    string(name: 'SG_NAME', defaultValue: '', description: 'CREATE_NEW SG: name (empty = {ENVIRONMENT}-pvc_cluster_sg)')
    booleanParam(
      name: 'ALLOW_ALL',
      defaultValue: false,
      description: '''CREATE_NEW SG only. Ingress is always all protocols and all ports (AWS "All traffic", protocol -1) — this flag chooses WHO can reach the cluster, not which TCP ports.
Unchecked (false, recommended): inbound all traffic from ALLOWED_CIDRS only (office/Jenkins /32s). ALLOWED_CIDRS is ignored for external ingress when checked true.
Checked (true): inbound all traffic from 0.0.0.0/0 (public internet). ALLOWED_PORTS does not narrow ports in either case.'''
    )
    string(
      name: 'ALLOWED_CIDRS',
      defaultValue: '["137.83.231.109/32", "137.83.231.11/32", "208.127.31.110/32", "208.127.31.11/32", "139.180.248.227/32", "54.254.32.236/32"]',
      description: '''CREATE_NEW SG when ALLOW_ALL=false: JSON array of source CIDRs (compact JSON, e.g. ["1.2.3.4/32"]). Each CIDR gets one rule: all protocols/ports inbound (not per-port TCP). Include Jenkins agent egress IP for SSH/Ansible. Ignored for external ingress when ALLOW_ALL=true (world-open). SG_MODE=USE_EXISTING: edit rules in AWS console instead.'''
    )
    string(
      name: 'ALLOWED_PORTS',
      defaultValue: '[22,443,80,7180,7183,7182,81,5050,3000,9090,9093,8089]',
      description: '''Not applied to Terraform security group rules (ALLOW_ALL true or false). Ingress is always all traffic from ALLOWED_CIDRS or 0.0.0.0/0; changing this list does not open or close individual TCP ports.
Kept for .tfvars.yaml / docs — typical ports: 22 SSH; 80/443 HTTP(S); 7180/7182/7183 CM; 81 Caddy deployment portal (deployment_portal_http_port, ops host, usually ipaserver); 5050 pgAdmin; 3000 Grafana; 9090 Prometheus; 9093 Alertmanager; 8089 cAdvisor. CREATE_NEW SG with ALLOW_ALL=false already allows all ports from ALLOWED_CIDRS. USE_EXISTING SG: ensure those ports are open from Jenkins/office CIDRs.'''
    )
    string(
      name: 'CLDR_EIP_NAME',
      defaultValue: '',
      description: '''When CREATE_EIP=true (TERRAFORM): AWS Name tag for the Elastic IP attached to the Cloudera Manager host (cldr-mngr). Empty = {ENVIRONMENT}-cldr-mngr-eip. Does not control security group ports — use ALLOW_ALL + ALLOWED_CIDRS for ingress.'''
    )
    string(name: 'OWNER', defaultValue: 'ksahu-ygulati', description: 'Owner tag — required for Terraform/Ansible if not set in tfvars')
    string(name: 'AWS_REGION', defaultValue: 'ap-southeast-1', description: 'AWS region override (e.g. ap-southeast-1)')
    string(name: 'AMI_ID', defaultValue: 'ami-0b27b9fc2d80a5994', description: 'RHEL 10.2 AMI override for all instance groups in ap-southeast-1 (empty = use tfvars)')
    string(name: 'CLDR_MNGR_COUNT', defaultValue: '1', description: 'CM host count override (positive integer)')
    string(name: 'CLDR_MNGR_INSTANCE_TYPE', defaultValue: 'm6a.4xlarge', description: 'CM instance type override (16 vCPU, 64 GiB)')
    string(name: 'CLDR_MNGR_VOLUME_SIZE', defaultValue: '300', description: 'CM root volume GB override (positive integer)')
    string(name: 'IPA_SERVER_COUNT', defaultValue: '1', description: 'FreeIPA server count override')
    string(name: 'IPA_SERVER_INSTANCE_TYPE', defaultValue: 'm6a.large', description: 'FreeIPA instance type override (2 vCPU, 8 GiB)')
    string(name: 'PVCBASE_MASTER_COUNT', defaultValue: '1', description: 'CDH base master count override')
    string(name: 'PVCBASE_MASTER_INSTANCE_TYPE', defaultValue: 'm6a.4xlarge', description: 'CDH base master instance type override (16 vCPU, 64 GiB)')
    string(name: 'PVCBASE_WORKER_COUNT', defaultValue: '3', description: 'CDH base worker count override')
    string(name: 'PVCBASE_WORKER_INSTANCE_TYPE', defaultValue: 'm6a.4xlarge', description: 'CDH base worker instance type override (16 vCPU, 64 GiB)')
    string(name: 'PVCECS_MASTER_COUNT', defaultValue: '1', description: 'ECS master count override')
    string(name: 'PVCECS_MASTER_INSTANCE_TYPE', defaultValue: 'm6a.8xlarge', description: 'ECS master instance type override (32 vCPU, 128 GiB)')
    string(name: 'PVCECS_WORKER_COUNT', defaultValue: '7', description: 'ECS worker count override')
    string(name: 'PVCECS_WORKER_INSTANCE_TYPE', defaultValue: 'm6a.8xlarge', description: 'ECS worker instance type override (32 vCPU, 128 GiB)')
    string(name: 'TFVARS_FILE', defaultValue: '.tfvars.yaml', description: 'Config file path relative to repo root (empty = auto-detect)')
    string(
      name: 'EXECUTION_BRANCH',
      defaultValue: 'main',
      description: 'Git branch to checkout for this run (no spaces or ..). Default main. CM_TLS_KRB_LDAP Auto-TLS realign needs main at b03af5a+ (PR #188).'
    )
    string(name: 'NOTIFICATION_EMAIL', defaultValue: 'ksahu@cloudera.com', description: 'Primary email recipient; a different triggering user email is appended automatically')
    text(
      name: 'ANSIBLE_GROUP_VARS_YAML',
      defaultValue: '''# Ansible group_vars overrides (any valid key: value mapping)
# Example:
# ipaserver_domain: cldr.internal.arpa
# cluster_domain_skip_ozone_hostname_validation: true   # legacy brownfield .local only
# cdh_version: "7.3.5"
# ecs_pvc_ds_version: "1.5.5-h40000"
# monitoring_stack_enabled: false   # optional — prefer MONITORING_STACK_ENABLED checkbox above
# cm_autotls_force_run: true       # CM_TLS_KRB_LDAP — force generateCmca when CM already has Auto-TLS
''',
      description: 'Ansible group_vars YAML overrides. Any valid key is accepted. Dedicated Jenkins parameters, when set, take precedence over matching textarea values.'
    )
    string(name: 'AD_JOIN_USER', defaultValue: '', description: 'AD only: account used to join Linux hosts. Empty = config.yml ad_join_user.')
    password(name: 'AD_JOIN_PASSWORD', defaultValue: '', description: 'AD only: password for AD_JOIN_USER. Also used for KDC/LDAP when their password fields are empty.')
    string(name: 'AD_KDC_ADMIN_USER', defaultValue: '', description: 'AD only: CM Kerberos credential-import account. Empty = AD_JOIN_USER.')
    password(name: 'AD_KDC_ADMIN_PASSWORD', defaultValue: '', description: 'AD only: CM Kerberos credential-import password. Empty = AD_JOIN_PASSWORD.')
    string(name: 'AD_LDAP_BIND_DN', defaultValue: '', description: 'AD only: full bind DN used by CM LDAP searches. Empty = config.yml ad_ldap_bind_dn.')
    password(name: 'AD_LDAP_BIND_PASSWORD', defaultValue: '', description: 'AD only: CM LDAP bind password. Empty = AD_JOIN_PASSWORD.')
    string(name: 'CM_REPO_USERNAME', defaultValue: '', description: 'Required for CM_INSTALL: archive.cloudera.com username')
    password(name: 'CM_REPO_PASSWORD', defaultValue: '', description: 'Required for CM_INSTALL: archive.cloudera.com password')
    text(
      name: 'CM_LICENSE_CONTENT',
      defaultValue: '',
      description: 'Required for CM_INSTALL: complete Cloudera license file content (multiline).'
    )
    booleanParam(
      name: 'MONITORING_STACK_ENABLED',
      defaultValue: true,
      description: 'Deploy Grafana/Prometheus/Alertmanager/cAdvisor/exporters with playbook 32 when MONITORING is selected. Select PORTAL separately if the Caddy foundation is not already installed.'
    )
    booleanParam(
      name: 'DEPLOYMENT_PORTAL_ENABLED',
      defaultValue: true,
      description: 'Bootstrap the direct-IP Caddy deployment portal on the ops host with playbook 10 when PORTAL is selected. Host-based vhosts are disabled by default.'
    )
    booleanParam(
      name: 'ECS_DATA_SERVICES_DEPLOY_ENABLED',
      defaultValue: false,
      description: 'Enable playbook 34 when ECS_DATA_SERVICES is selected. Select one or more ECS_DEPLOY_* service boxes below. ECS_POST_INSTALL_TASKS normally prepares/reuses the automation API key first.'
    )
    string(
      name: 'ECS_IAM_BOOTSTRAP_CREDENTIAL_ID',
      defaultValue: '',
      description: 'Optional Jenkins Username/Password credential: username = one-time ECS admin access-key ID, password = private key. Automation creates and uses cldr-automation-sa instead of retaining this admin key.'
    )
    booleanParam(
      name: 'ECS_DEPLOY_CDW',
      defaultValue: false,
      description: 'Playbook 34: install Cloudera Data Warehouse (CDW) on ECS.'
    )
    booleanParam(
      name: 'ECS_DEPLOY_CDE',
      defaultValue: false,
      description: 'Playbook 34: install Cloudera Data Engineering (CDE) on ECS.'
    )
    booleanParam(
      name: 'ECS_DEPLOY_CAI',
      defaultValue: false,
      description: 'Playbook 34: install Cloudera AI (CAI / ML workspace) on ECS.'
    )
    booleanParam(
      name: 'ECS_DEPLOY_CAI_REGISTRY',
      defaultValue: false,
      description: 'Playbook 34: install CAI Model Registry (requires [sdx] inventory for Ozone S3).'
    )
    booleanParam(
      name: 'ECS_LDAP_ENABLED',
      defaultValue: true,
      description: 'ECS_POST_INSTALL_TASKS: sync the FreeIPA, AD, or external LDAP provider to the healthy ECS control plane.'
    )
    booleanParam(
      name: 'ECS_LDAP_ADMIN_USER_ENABLED',
      defaultValue: true,
      description: 'ECS_POST_INSTALL_TASKS: create FreeIPA <prefix>admin or use the existing AD/external LDAP user, then assign ECS IAM admin roles.'
    )
    // Hidden advanced inputs: full colored Ansible output; plain per-host lines disabled.
  }

  options {
    skipDefaultCheckout(true)
    disableConcurrentBuilds(abortPrevious: false)
    timeout(time: 8, unit: 'HOURS')
    timestamps()
    ansiColor('xterm')
    buildDiscarder(logRotator(numToKeepStr: '30'))
  }

  environment {
    LANG = 'C.UTF-8'
    LC_ALL = 'C.UTF-8'
    TERM = 'xterm'
    UI_ASCII = '1'
    // Hidden console controls use FULL_COLORED with plain per-host lines disabled.
    JENKINS_PLAIN_LOG = '0'
    JENKINS_ANSI_CONSOLE = '1'
    FORCE_COLOR = '1'
    UI_COLOR = '1'
    ANSIBLE_FORCE_COLOR = '1'
    PY_COLORS = '1'
    NO_COLOR = '0'
    ANSIBLE_NOCOLOR = '0'
    JENKINS_ANSIBLE_VERBOSE_OUTPUT = '0'
    ANSIBLE_DISPLAY_OK_HOSTS = 'true'
    ANSIBLE_DISPLAY_SKIPPED_HOSTS = 'true'
    REPO_ROOT = "${WORKSPACE}"
    LOG_DIR = "${WORKSPACE}/jenkins/artifacts"
    HOL_AUTO_EXEC_DIR = "/home/holautosa/HOL_AUTO_EXEC_DIR"
    JENKINS_OWNER = "${params.OWNER?.trim() ?: ''}"
    JENKINS_ENVIRONMENT = "${params.ENVIRONMENT?.trim() ?: ''}"
    JENKINS_AWS_REGION = "${params.AWS_REGION?.trim() ?: ''}"
    JENKINS_AMI_ID = "${params.AMI_ID?.trim() ?: ''}"
    JENKINS_CLDR_MNGR_COUNT = "${params.CLDR_MNGR_COUNT?.trim() ?: ''}"
    JENKINS_CLDR_MNGR_INSTANCE_TYPE = "${params.CLDR_MNGR_INSTANCE_TYPE?.trim() ?: ''}"
    JENKINS_CLDR_MNGR_VOLUME_SIZE = "${params.CLDR_MNGR_VOLUME_SIZE?.trim() ?: ''}"
    JENKINS_IPA_SERVER_COUNT = "${params.IPA_SERVER_COUNT?.trim() ?: ''}"
    JENKINS_IPA_SERVER_INSTANCE_TYPE = "${params.IPA_SERVER_INSTANCE_TYPE?.trim() ?: ''}"
    JENKINS_PVCBASE_MASTER_COUNT = "${params.PVCBASE_MASTER_COUNT?.trim() ?: ''}"
    JENKINS_PVCBASE_MASTER_INSTANCE_TYPE = "${params.PVCBASE_MASTER_INSTANCE_TYPE?.trim() ?: ''}"
    JENKINS_PVCBASE_WORKER_COUNT = "${params.PVCBASE_WORKER_COUNT?.trim() ?: ''}"
    JENKINS_PVCBASE_WORKER_INSTANCE_TYPE = "${params.PVCBASE_WORKER_INSTANCE_TYPE?.trim() ?: ''}"
    JENKINS_PVCECS_MASTER_COUNT = "${params.PVCECS_MASTER_COUNT?.trim() ?: ''}"
    JENKINS_PVCECS_MASTER_INSTANCE_TYPE = "${params.PVCECS_MASTER_INSTANCE_TYPE?.trim() ?: ''}"
    JENKINS_PVCECS_WORKER_COUNT = "${params.PVCECS_WORKER_COUNT?.trim() ?: ''}"
    JENKINS_PVCECS_WORKER_INSTANCE_TYPE = "${params.PVCECS_WORKER_INSTANCE_TYPE?.trim() ?: ''}"
    VPC_MODE = "${params.VPC_MODE}"
    SG_MODE = "${params.SG_MODE}"
    JENKINS_VPC_MODE = "${params.VPC_MODE}"
    JENKINS_SG_MODE = "${params.SG_MODE}"
    JENKINS_CREATE_EIP = "${params.CREATE_EIP}"
    JENKINS_VPC_NAME = "${params.VPC_NAME?.trim() ?: ''}"
    JENKINS_VPC_CIDR_BLOCK = "${params.VPC_CIDR_BLOCK?.trim() ?: ''}"
    JENKINS_VPC_AZS = "${params.VPC_AZS?.trim() ?: ''}"
    JENKINS_VPC_PUBLIC_SUBNETS_CIDR = "${params.VPC_PUBLIC_SUBNETS_CIDR?.trim() ?: ''}"
    JENKINS_VPC_PRIVATE_SUBNETS_CIDR = "${params.VPC_PRIVATE_SUBNETS_CIDR?.trim() ?: ''}"
    JENKINS_ENABLE_NAT_GATEWAY = "${params.ENABLE_NAT_GATEWAY}"
    JENKINS_ENABLE_VPN_GATEWAY = "${params.ENABLE_VPN_GATEWAY}"
    JENKINS_EXISTING_SG_NAME = "${params.EXISTING_SG_NAME?.trim() ?: ''}"
    JENKINS_SG_NAME = "${params.SG_NAME?.trim() ?: ''}"
    JENKINS_ALLOW_ALL = "${params.ALLOW_ALL}"
    JENKINS_ALLOWED_CIDRS = "${params.ALLOWED_CIDRS?.trim() ?: ''}"
    JENKINS_ALLOWED_PORTS = "${params.ALLOWED_PORTS?.trim() ?: ''}"
    JENKINS_CLDR_EIP_NAME = "${params.CLDR_EIP_NAME?.trim() ?: ''}"
    EXECUTION_BRANCH = "${resolveExecutionBranch()}"
    GIT_BRANCH = "${resolveExecutionBranch()}"
    TFVARS_FILE = "${params.TFVARS_FILE?.trim() ?: ''}"
    DRY_RUN = "${params.DRY_RUN}"
    DESTROY_STACK_CONFIRM = 'true'
    CLEANUP_BEFORE_DESTROY = "${params.CLEANUP_BEFORE_DESTROY}"
    EC2_STARTSTOP_OPERATION = 'describe'
    EC2_STARTSTOP_GROUPS = ''
    EC2_STARTSTOP_CONFIRM = 'false'
    EC2_STARTSTOP_DEPLOY_SCRIPT = "${params.EC2_STARTSTOP_DEPLOY_SCRIPT}"
    EC2_STARTSTOP_RUN_SCRIPT = 'false'
    CREDENTIALS_USER = "${params.CREDENTIALS_USER?.trim() ?: 'holautosa'}"
    ANSIBLE_CONTROL_VIA_JENKINS = '1'
    CM_API_PREFER_PRIVATE_IP = 'false'
    ANSIBLE_CONTROLLER_OUTSIDE_VPC = 'true'
    DEPLOYMENT_PORTAL_URL_VERIFY_SKIP_VPC = 'true'
    PIPELINE_STAGES = "${params.PIPELINE_STAGES?.trim() ?: ''}"
    VALIDATION_CHECKS = 'TOOLS,AWS_CREDS,TFVARS,INVENTORY'
    BUILD_RESULT = 'IN_PROGRESS'
    MAIL_TO = "${params.NOTIFICATION_EMAIL?.trim() ?: 'ksahu@cloudera.com'}"
  }

  stages {
    stage('Build') {
      steps {
        script {
          def stages = effectivePipelineStages(params.PIPELINE_STAGES)
          def deploymentPrefix = params.ENVIRONMENT?.trim()
          def label = "#${BUILD_NUMBER}"
          if (deploymentPrefix) { label += " — ${deploymentPrefix}" }
          label += " — ${stages.join('+')}"
          if (params.DRY_RUN == true || "${params.DRY_RUN}" == 'true') { label += ' (dry-run)' }
          currentBuild.displayName = label
        }
      }
    }

    stage('DRY RUN: Reload Jenkinsfile') {
      when { expression { return isRefreshRequested() } }
      steps {
        sh 'echo "Reloading Jenkinsfile parameters for job ${JOB_NAME} [${BUILD_NUMBER}] (${BUILD_URL})"'
        script {
          currentBuild.result = 'ABORTED'
          currentBuild.description = 'Jenkinsfile parameters reloaded. Re-run Build with Parameters.'
          error('DRY RUN COMPLETED — Jenkinsfile parameters reloaded.')
        }
      }
    }

    stage('Resolve Stages') {
      steps {
        script {
          def cfg = applyResolvedPipelineStages()
          echo "Resolved stages: validate=${cfg.runValidate}, terraform=${cfg.runTerraform}, destroy=${cfg.runDestroyStack}, ansible=${cfg.runAnsible}, phases=${cfg.ansiblePhases}"
          echo "Ansible stage order: ${cfg.selectedAnsibleStages ?: '(none)'}"
          echoPipelineStagesQuickReference()
          if (cfg.runValidate != 'true' && cfg.runTerraform != 'true' && cfg.runAnsible != 'true' && cfg.runDestroyStack != 'true' && cfg.runStartstopAutomation != 'true') {
            error("No pipeline work resolved from PIPELINE_STAGES='${params.PIPELINE_STAGES}'. Use valid checkboxes or REFRESH_JENKINSFILE=YES.")
          }
          echo "Validation checks: ${cfg.validationChecks}"
          echo "AWS creds: USE_CREDENTIALS_USER_AWS=${env.USE_CREDENTIALS_USER_AWS}, AWS_USE_INSTANCE_ROLE=${env.AWS_USE_INSTANCE_ROLE}"
        }
      }
    }

    stage('Check Parameters') {
      steps {
        script {
          validatePipelineInputs()
        }
      }
    }

    stage('Prepare Workspace') {
      steps {
        sh '''
          set -euo pipefail
          if [[ -f scripts/lib/holautosa_exec_dir.sh ]] &&
             [[ -d terraform-code/cloudera-pvc-terraform ]]; then
            export ENVIRONMENT="${JENKINS_ENVIRONMENT:-development}"
            export CREDENTIALS_USER="${CREDENTIALS_USER:-holautosa}"
            # Preserve state and generated keys left by a failed Terraform apply
            # before CleanBeforeCheckout removes the prior workspace.
            source scripts/lib/holautosa_exec_dir.sh
            current_state="terraform-code/cloudera-pvc-terraform/terraform.tfstate.d/${ENVIRONMENT}/terraform.tfstate"
            if [[ -f "$current_state" ]] && prepare_holautosa_workdir; then
              persist_terraform_state_from_workspace terraform-code/cloudera-pvc-terraform
              persist_ansible_artifacts_from_workspace "${WORKSPACE:-$PWD}"
              echo "Salvaged failed Terraform state before checkout: ${ENVIRONMENT}"
            fi
          fi
          chmod +x jenkins/scripts/clean-workspace-pycache.sh 2>/dev/null || true
          pycache_sudo=0
          if [[ -x jenkins/scripts/clean-workspace-pycache.sh ]]; then
            bash jenkins/scripts/clean-workspace-pycache.sh
          elif [[ -d ansible-playbooks ]]; then
            while IFS= read -r -d '' d; do
              chmod -R u+w "$d" 2>/dev/null || true
              if rm -rf "$d" 2>/dev/null; then
                continue
              fi
              if sudo -n rm -rf "$d" 2>/dev/null; then
                pycache_sudo=1
              fi
            done < <(find ansible-playbooks -type d -name __pycache__ -print0 2>/dev/null || true)
          fi
          ws="${WORKSPACE:-$PWD}"
          credentials_user="${CREDENTIALS_USER:-holautosa}"
          credentials_home="${CREDENTIALS_HOME:-}"
          if [[ -z "$credentials_home" ]]; then
            credentials_home="$(getent passwd "$credentials_user" 2>/dev/null | cut -d: -f6 || true)"
          fi
          if [[ -z "$credentials_home" ]]; then
            echo "ERROR: Could not resolve home directory for credentials user $credentials_user" >&2
            exit 1
          fi
          cdp_state_dir="${CDP_STATE_DIR:-$credentials_home/.local/state/cdp-onprem-automation}"
          if ! mkdir -p "$cdp_state_dir" 2>/dev/null ||
             ! probe="$(mktemp "$cdp_state_dir/.write-test.XXXXXX" 2>/dev/null)"; then
            echo "ERROR: Persistent CDP state directory is not writable: $cdp_state_dir" >&2
            exit 1
          fi
          rm -f "$probe"
          echo "Persistent ECS state directory: $cdp_state_dir"
          for state_file in ecs-automation-api-credentials.yml ecs-data-services-catalog.yml; do
            source_file="$ws/jenkins/artifacts/$state_file"
            target_file="$cdp_state_dir/$state_file"
            if [[ -f "$source_file" && ! -f "$target_file" ]]; then
              install -m 0600 "$source_file" "$target_file"
              echo "Migrated persistent ECS state outside Git checkout: $state_file"
            fi
          done
          cdp_cli_tools="$ws/jenkins/artifacts/.tools"
          if [[ -d "$cdp_cli_tools" ]]; then
            chmod -R u+w "$cdp_cli_tools" 2>/dev/null || true
            if ! rm -rf "$cdp_cli_tools" 2>/dev/null; then
              sudo -n rm -rf "$cdp_cli_tools"
              pycache_sudo=1
            fi
          fi
          if [[ "$pycache_sudo" == 1 ]] || { [[ -d "$ws/.git/objects" ]] && ! [[ -w "$ws/.git/objects" ]]; }; then
            bash jenkins/scripts/clean-workspace-pycache.sh --restore-workspace-owner
          fi
        '''
      }
    }

    stage('Checkout') {
      steps {
        script {
          if (fileExists('.git')) {
            sh '''
              set -euo pipefail
              echo 'Pruning stale remote-tracking branches before checkout'
              git remote prune origin
            '''
          }
        }
        checkout([
          $class: 'GitSCM',
          branches: [[name: "*/${resolveExecutionBranch()}"]],
          doGenerateSubmoduleConfigurations: false,
          extensions: [
            [$class: 'PruneStaleBranch'],
            [$class: 'CleanBeforeCheckout']
          ],
          userRemoteConfigs: scm.userRemoteConfigs
        ])
        sh """
          set -euo pipefail
          echo "Checked out branch: ${shellEscape(resolveExecutionBranch())}"
          git rev-parse HEAD
          git log -1 --oneline
        """
        sh '''
          set -euo pipefail
          find jenkins/scripts -maxdepth 1 -name '*.sh' -exec chmod +x {} +
          chmod +x clone_and_run_terraform.sh clone_and_run_terraform_destroy.sh clone_and_run_pvc_automation.sh generate_inventory.sh 2>/dev/null || true
        '''
        sh """
          set -euo pipefail
          export CREDENTIALS_USER='${params.CREDENTIALS_USER?.trim() ?: 'holautosa'}'
          export ENVIRONMENT='${params.ENVIRONMENT?.trim() ?: 'development'}'
          export HOL_AUTO_EXEC_DIR='${env.HOL_AUTO_EXEC_DIR}'
          bash jenkins/scripts/setup-holautosa-workdir.sh
        """
      }
    }

    stage('Validate Prerequisites') {
      when { expression { return env.RUN_VALIDATE == 'true' } }
      steps {
        sh '''
          set -euo pipefail
          mkdir -p "${LOG_DIR}"
          export PATH="${HOME}/.local/bin:${PATH}"
          export VALIDATION_CHECKS="${VALIDATION_CHECKS}"
          export REQUIRE_INVENTORY="${REQUIRE_INVENTORY:-false}"
          export VALIDATE_INVENTORY="${VALIDATE_INVENTORY:-false}"
          export REQUIRE_ANSIBLE="${REQUIRE_ANSIBLE:-false}"
          export REQUIRE_TERRAFORM="${REQUIRE_TERRAFORM:-false}"
          export RUN_DESTROY_STACK="${RUN_DESTROY_STACK:-false}"
          export RUN_STARTSTOP_AUTOMATION="${RUN_STARTSTOP_AUTOMATION:-false}"
          export AWS_USE_INSTANCE_ROLE="${AWS_USE_INSTANCE_ROLE:-false}"
          export CREDENTIALS_USER="${CREDENTIALS_USER:-holautosa}"
          ./jenkins/scripts/validate-prereqs.sh
        '''
      }
    }

    stage('Terraform — Provision EC2') {
      when { expression { return env.RUN_TERRAFORM == 'true' } }
      steps {
        sh '''
          set -euo pipefail
          export AWS_USE_INSTANCE_ROLE="${AWS_USE_INSTANCE_ROLE:-false}"
          export CREDENTIALS_USER="${CREDENTIALS_USER:-holautosa}"
          # shellcheck source=jenkins/scripts/aws-credential-check.sh
          source ./jenkins/scripts/aws-credential-check.sh
          aws_apply_instance_role_if_enabled
          ./jenkins/scripts/run-terraform.sh
        '''
      }
    }

    stage('ECS Cleanup — Destructive Rebuild') {
      when { expression { return shouldRunAnsibleStage('ECS_CLEANUP') } }
      steps { script { runAnsibleDeployPhase('ecs_cleanup') } }
    }

    stage('Ansible 1 — Prerequisites') {
      when { expression { return shouldRunAnsibleStage('PREREQS') } }
      steps { script { runAnsibleDeployPhase('1') } }
    }
    stage('Ansible 2 — Deployment Portal (bootstrap)') {
      when { expression { return shouldRunAnsibleStage('PORTAL') && portalDeployEnabled() } }
      steps { script { runAnsibleDeployPhase('portal') } }
      post {
        always {
          sh './jenkins/scripts/build-access-urls.sh || true'
        }
      }
    }
    stage('Ansible 3 — Monitoring Stack') {
      when { expression { return shouldRunAnsibleStage('MONITORING') && monitoringStackEnabled() } }
      steps { script { runAnsibleDeployPhase('monitoring') } }
    }
    stage('Ansible 4 — Identity') {
      when { expression { return shouldRunAnsibleStage('IDENTITY') } }
      steps { script { runAnsibleDeployPhase('2') } }
    }
    stage('Ansible 5 — CM Install') {
      when { expression { return shouldRunAnsibleStage('CM_INSTALL') } }
      steps { script { runAnsibleDeployPhase('3') } }
    }
    stage('Ansible 6 — CM TLS / Kerberos / LDAP') {
      when { expression { return shouldRunAnsibleStage('CM_TLS_KRB_LDAP') } }
      steps { script { runAnsibleDeployPhase('cm_tls') } }
    }
    stage('Ansible 7 — CDH Base Cluster') {
      when { expression { return shouldRunAnsibleStage('CDH_INSTALL') } }
      steps { script { runAnsibleDeployPhase('cdh') } }
    }
    stage('Ansible 8 — ECS Cluster') {
      when { expression { return shouldRunAnsibleStage('ECS_INSTALL') } }
      steps { script { runAnsibleDeployPhase('ecs') } }
    }
    stage('Ansible 9 — ECS Post-Install Tasks') {
      when { expression { return shouldRunAnsibleStage('ECS_POST_INSTALL_TASKS') } }
      steps { script { runAnsibleDeployPhase('8') } }
    }
    stage('Ansible 10 — ECS Data Services') {
      when { expression { return shouldRunAnsibleStage('ECS_DATA_SERVICES') } }
      steps { script { runAnsibleDeployPhase('7') } }
    }

    stage('EC2 Start/Stop Automation') {
      when { expression { return env.RUN_STARTSTOP_AUTOMATION == 'true' } }
      steps {
        sh '''
          set -euo pipefail
          export AWS_USE_INSTANCE_ROLE="${AWS_USE_INSTANCE_ROLE:-false}"
          export CREDENTIALS_USER="${CREDENTIALS_USER:-holautosa}"
          export EC2_STARTSTOP_OPERATION="${EC2_STARTSTOP_OPERATION:-describe}"
          export EC2_STARTSTOP_GROUPS="${EC2_STARTSTOP_GROUPS:-}"
          export EC2_STARTSTOP_ENVIRONMENT="${JENKINS_ENVIRONMENT:-${ENVIRONMENT:-development}}"
          export EC2_STARTSTOP_NON_INTERACTIVE=1
          export EC2_STARTSTOP_DEPLOY_SCRIPT="${EC2_STARTSTOP_DEPLOY_SCRIPT:-true}"
          export EC2_STARTSTOP_RUN_SCRIPT="${EC2_STARTSTOP_RUN_SCRIPT:-false}"
          # shellcheck source=jenkins/scripts/aws-credential-check.sh
          source ./jenkins/scripts/aws-credential-check.sh
          aws_apply_instance_role_if_enabled
          ./jenkins/scripts/run-ec2-startstop-automation.sh
        '''
      }
    }

    stage('Destroy Stack') {
      when { expression { return env.RUN_DESTROY_STACK == 'true' } }
      steps {
        sh '''
          set -euo pipefail
          export AWS_USE_INSTANCE_ROLE="${AWS_USE_INSTANCE_ROLE:-false}"
          export CREDENTIALS_USER="${CREDENTIALS_USER:-holautosa}"
          export DESTROY_STACK_CONFIRM=true
          export CLEANUP_BEFORE_DESTROY="${CLEANUP_BEFORE_DESTROY:-false}"
          export DRY_RUN="${DRY_RUN:-false}"
          # shellcheck source=jenkins/scripts/aws-credential-check.sh
          source ./jenkins/scripts/aws-credential-check.sh
          aws_apply_instance_role_if_enabled
          ./jenkins/scripts/run-destroy-stack.sh
        '''
      }
    }

    stage('Build Summary') {
      steps {
        script {
          sh """
            set -euo pipefail
            export BUILD_RESULT='${currentBuild.currentResult ?: 'SUCCESS'}'
            export PIPELINE_ACTION='${env.PIPELINE_ACTION ?: 'n/a'}'
            export PIPELINE_STAGES='${params.PIPELINE_STAGES ?: ''}'
            export ANSIBLE_PHASES='${env.ANSIBLE_PHASES ?: ''}'
            ./jenkins/scripts/collect-artifacts.sh
            ./jenkins/scripts/build-summary.sh
            if [ -f jenkins/artifacts/access-urls.txt ]; then
              echo '========== CDP access URLs (portal / CM / Caddy) =========='
              cat jenkins/artifacts/access-urls.txt
              echo '=========================================================='
            fi
          """
        }
      }
    }
  }

  post {
    success {
      script {
        env.BUILD_RESULT = 'SUCCESS'
        sh '''
          set -eo pipefail
          export BUILD_RESULT=SUCCESS
          export PIPELINE_ACTION="${PIPELINE_ACTION:-n/a}"
          export PIPELINE_STAGES="${PIPELINE_STAGES:-}"
          ./jenkins/scripts/collect-artifacts.sh || true
          ./jenkins/scripts/build-summary.sh || true
        '''
        archivePipelineArtifacts()
        try {
          sendPipelineEmail('SUCCESS')
        } catch (Exception e) {
          echo "WARN: success email failed: ${e.message}"
        }
      }
    }

    failure {
      script {
        env.BUILD_RESULT = 'FAILURE'
        def extracted = ''
        try {
          extracted = sh(
            script: './jenkins/scripts/extract-errors.sh 2>/dev/null | tail -60',
            returnStdout: true
          ).trim()
        } catch (ignored) {
          extracted = ''
        }
        if (extracted) {
          currentBuild.description = extracted.take(4000)
          env.ERROR_MESSAGE = extracted.take(4000)
        } else {
          currentBuild.description = 'Pipeline failed — see Jenkins console and attached logs.'
          env.ERROR_MESSAGE = currentBuild.description
        }
        sh '''
          set -eo pipefail
          export BUILD_RESULT=FAILURE
          export ERROR_MESSAGE="${ERROR_MESSAGE:-Pipeline failed}"
          export PIPELINE_ACTION="${PIPELINE_ACTION:-n/a}"
          export PIPELINE_STAGES="${PIPELINE_STAGES:-}"
          ./jenkins/scripts/collect-artifacts.sh || true
          ./jenkins/scripts/build-summary.sh || true
        '''
        archivePipelineArtifacts()
        try {
          sendPipelineEmail('FAILURE')
        } catch (Exception e) {
          echo "WARN: failure email failed: ${e.message}"
        }
      }
    }

    unstable {
      script {
        env.BUILD_RESULT = 'UNSTABLE'
        sh '''
          set -eo pipefail
          export BUILD_RESULT=UNSTABLE
          export PIPELINE_ACTION="${PIPELINE_ACTION:-n/a}"
          export PIPELINE_STAGES="${PIPELINE_STAGES:-}"
          ./jenkins/scripts/collect-artifacts.sh || true
          ./jenkins/scripts/build-summary.sh || true
        '''
        archivePipelineArtifacts()
        try {
          sendPipelineEmail('UNSTABLE')
        } catch (Exception e) {
          echo "WARN: unstable email failed: ${e.message}"
        }
      }
    }

    aborted {
      script {
        env.BUILD_RESULT = 'ABORTED'
      }
    }

    cleanup {
      echo "Pipeline cleanup complete for build ${env.BUILD_NUMBER}"
    }
  }
}

def defaultPipelineStages() {
  return 'VALIDATE,TERRAFORM,PORTAL,STARTSTOP_AUTOMATION'
}

def defaultValidationChecks() {
  return 'TOOLS,AWS_CREDS,TFVARS,INVENTORY'
}

def isParamEnabled(def value) {
  if (value == null) {
    return false
  }
  if (value instanceof Boolean) {
    return value
  }
  def text = value.toString().trim()
  if (!text) {
    return false
  }
  return text ==~ /(?i)(Y|YES|T|TRUE|ON|1)/
}

def credentialsUserAwsEnabled() {
  if (params.containsKey('USE_CREDENTIALS_USER_AWS')) {
    return isParamEnabled(params.USE_CREDENTIALS_USER_AWS)
  }
  // Legacy jobs before parameter rename: AWS_USE_INSTANCE_ROLE inverted
  return !isParamEnabled(params.AWS_USE_INSTANCE_ROLE)
}

def isRefreshRequested() {
  def refresh = params.REFRESH_JENKINSFILE
  if (refresh == null) {
    return false
  }
  if (refresh instanceof Boolean) {
    return refresh
  }
  def value = refresh.toString().trim()
  if (!value) {
    return false
  }
  return value ==~ /(?i)(Y|YES|T|TRUE|ON|RUN)/
}

def parseSelectedStages(def csv) {
  if (csv == null) {
    return []
  }
  if (csv instanceof Collection) {
    return csv.collectMany { parseSelectedStages(it) }
  }
  if (csv instanceof Object[]) {
    return csv.toList().collectMany { parseSelectedStages(it) }
  }
  def text = csv.toString().trim()
  if (!text) {
    return []
  }
  return text.split(',').collect { it.trim() }.findAll { it }
}

def orderedPipelineStageIds() {
  return [
    'VALIDATE', 'TERRAFORM', 'ECS_CLEANUP', 'PREREQS', 'PORTAL', 'MONITORING', 'IDENTITY',
    'CM_INSTALL', 'CM_TLS_KRB_LDAP', 'CDH_INSTALL', 'ECS_INSTALL',
    'ECS_POST_INSTALL_TASKS', 'ECS_DATA_SERVICES', 'STARTSTOP_AUTOMATION',
    'DESTROY_STACK',
  ]
}

def knownPipelineStages() {
  return orderedPipelineStageIds()
}

def orderedAnsibleStageIds() {
  return [
    'ECS_CLEANUP', 'PREREQS', 'PORTAL', 'MONITORING', 'IDENTITY', 'CM_INSTALL', 'CM_TLS_KRB_LDAP',
    'CDH_INSTALL', 'ECS_INSTALL', 'ECS_POST_INSTALL_TASKS', 'ECS_DATA_SERVICES',
  ]
}

def echoPipelineStagesQuickReference() {
  echo '''PIPELINE_STAGES quick reference (full table: Build parameter PIPELINE_STAGES_REFERENCE or jenkins/README.md):
  Copy-paste full path: VALIDATE,TERRAFORM,PREREQS,PORTAL,MONITORING,IDENTITY,CM_INSTALL,CM_TLS_KRB_LDAP,CDH_INSTALL,ECS_INSTALL,ECS_POST_INSTALL_TASKS
  Optional: ECS_CLEANUP, ECS_POST_INSTALL_TASKS, ECS_DATA_SERVICES, STARTSTOP_AUTOMATION, DESTROY_STACK | Job defaults: VALIDATE,TERRAFORM,PORTAL,STARTSTOP_AUTOMATION
  VALIDATE → prereqs script | TERRAFORM → EC2/inventory | PREREQS → Ansible 01-09 | PORTAL → foundation (10) | MONITORING → immediately after PORTAL (32)
  IDENTITY → phase 2 | CM_INSTALL → phase 3 | CM_TLS_KRB_LDAP → 27→28→29→30 | CDH_INSTALL → base cluster (31)
  ECS_INSTALL → (33 + CoreDNS + healthy console) | ECS_POST_INSTALL_TASKS → credentials/IAM/LDAP/portal after health | ECS_DATA_SERVICES → (34 data services only)
  STARTSTOP_AUTOMATION → ipaserver (EC2_STARTSTOP_DEPLOY_SCRIPT/ RUN_SCRIPT + OPERATION/GROUPS) | DESTROY_STACK → destroy (or DRY_RUN plan)
  Stage selection is exact and deduplicated. MONITORING adds only its required PORTAL foundation.'''
}

def ansiblePhaseForStage(String stageId) {
  def map = [
    'PREREQS'         : '1',
    'ECS_CLEANUP'     : 'ecs_cleanup',
    'IDENTITY'        : '2',
    'CM_INSTALL'      : '3',
    'PORTAL'          : 'portal',
    'CM_TLS_KRB_LDAP' : 'cm_tls',
    'CDH_INSTALL'     : 'cdh',
    'MONITORING'      : 'monitoring',
    'ECS_INSTALL'     : 'ecs',
    'ECS_POST_INSTALL_TASKS': '8',
    'ECS_DATA_SERVICES': '7',
  ]
  return map[stageId]
}

// Legacy Jenkins job UI values (before checkbox rename) and common typos.
def pipelineStageAliases() {
  return [
    'CDH'            : 'CDH_INSTALL',
    'ECS'            : 'ECS_INSTALL',
    'ECS_POST_INSTALL': 'ECS_POST_INSTALL_TASKS',
    'POST_INSTALL'   : 'ECS_POST_INSTALL_TASKS',
    'DATA_SERVICES'  : 'ECS_DATA_SERVICES',
    'DATASERVICES'   : 'ECS_DATA_SERVICES',
    'CM_TLS'         : 'CM_TLS_KRB_LDAP',
    'CM_TLS_KRB'     : 'CM_TLS_KRB_LDAP',
    'TLS_KRB_LDAP'   : 'CM_TLS_KRB_LDAP',
  ]
}

def portalDeployEnabled() {
  return isParamEnabled(params.DEPLOYMENT_PORTAL_ENABLED)
}

def monitoringStackEnabled() {
  return isParamEnabled(params.MONITORING_STACK_ENABLED)
}

def canonicalizePipelineStages(List stages) {
  def unique = []
  stages.each { stage ->
    def normalized = normalizePipelineStageToken(stage?.toString())
    if (normalized && !unique.contains(normalized)) {
      unique << normalized
    }
  }
  def ordered = orderedPipelineStageIds().findAll { unique.contains(it) }
  ordered.addAll(unique.findAll { !orderedPipelineStageIds().contains(it) })
  return ordered
}

def addImplicitDeploymentStages(List stages) {
  return canonicalizePipelineStages(stages)
}

def isDestroyStackOnly(List stages) {
  if (!stages.contains('DESTROY_STACK')) {
    return false
  }
  if (stages.contains('TERRAFORM')) {
    return false
  }
  return !stages.any { it in orderedAnsibleStageIds() }
}

def isStartstopAutomationOnly(List stages) {
  if (!stages.contains('STARTSTOP_AUTOMATION')) {
    return false
  }
  if (stages.contains('TERRAFORM')) {
    return false
  }
  return !stages.any { it in orderedAnsibleStageIds() }
}

def shouldRunAnsibleStage(String stageId) {
  if (env.PIPELINE_STAGES_RESOLVED != 'true') {
    applyResolvedPipelineStages()
  }
  if (env.RUN_ANSIBLE != 'true') {
    return false
  }
  def selected = (env.SELECTED_ANSIBLE_STAGES ?: '').split(',').collect { it.trim() }.findAll { it }
  return selected.contains(stageId)
}

def normalizePipelineStageToken(String token) {
  def aliases = pipelineStageAliases()
  // Accept UI typos / old job configs: ECS-INSTALL → ECS_INSTALL, CM-TLS-KRB-LDAP → CM_TLS_KRB_LDAP
  def upper = token?.trim()?.toUpperCase()?.replace('-', '_')
  if (!upper) {
    return upper
  }
  return aliases.get(upper, upper)
}

def effectivePipelineStages(def csv) {
  def stages = canonicalizePipelineStages(parseSelectedStages(csv))
  if (stages.isEmpty()) {
    echo "PIPELINE_STAGES not set — using default: ${defaultPipelineStages()}"
    stages = canonicalizePipelineStages(parseSelectedStages(defaultPipelineStages()))
  }
  return addImplicitDeploymentStages(stages)
}

def effectiveValidationChecks(def csv) {
  def checks = (csv?.toString()?.trim())
  if (!checks) {
    echo "VALIDATION_CHECKS not set — using default: ${defaultValidationChecks()}"
    return defaultValidationChecks()
  }
  return checks
}

def resolvePipelineStages(def stagesCsv, def validationCsv) {
  def stages = effectivePipelineStages(stagesCsv)
  def ansibleStageIds = orderedAnsibleStageIds().findAll { stages.contains(it) }
  def ansiblePhases = ansibleStageIds.collect { ansiblePhaseForStage(it) }
  def runTerraform = stages.contains('TERRAFORM') ? 'true' : 'false'
  def runDestroyStack = stages.contains('DESTROY_STACK') ? 'true' : 'false'
  def runStartstopAutomation = stages.contains('STARTSTOP_AUTOMATION') ? 'true' : 'false'
  def runAnsible = ansiblePhases.isEmpty() ? 'false' : 'true'
  def runValidate = stages.contains('VALIDATE') ? 'true' : 'false'
  def requireInventory = (runAnsible == 'true' && runTerraform != 'true') ? 'true' : 'false'
  def validationChecks = effectiveValidationChecks(validationCsv)
  if (requireInventory == 'true' && !validationChecks.contains('INVENTORY')) {
    validationChecks = "${validationChecks},INVENTORY"
  }
  if (isDestroyStackOnly(stages)) {
    def tokens = validationChecks.split(',').collect { it.trim() }.findAll { it }
    def trimmed = tokens.findAll { !(it in ['INVENTORY', 'ANSIBLE_SYNTAX']) }
    if (trimmed.size() != tokens.size()) {
      echo 'INFO: DESTROY_STACK-only — skipping INVENTORY and ANSIBLE_SYNTAX validation (not required for terraform destroy).'
    }
    if (trimmed.isEmpty()) {
      trimmed = ['TOOLS', 'AWS_CREDS', 'TFVARS']
    }
    validationChecks = trimmed.join(',')
  }
  if (isStartstopAutomationOnly(stages)) {
    def tokens = validationChecks.split(',').collect { it.trim() }.findAll { it }
    if (!tokens.contains('INVENTORY')) {
      tokens << 'INVENTORY'
    }
    validationChecks = tokens.join(',')
    requireInventory = 'true'
    validateInventory = 'true'
  }
  def summary = stages.isEmpty() ? 'none' : stages.join('+')
  return [
    runValidate           : runValidate,
    runTerraform            : runTerraform,
    runDestroyStack         : runDestroyStack,
    runStartstopAutomation  : runStartstopAutomation,
    runAnsible              : runAnsible,
    ansiblePhases           : ansiblePhases.join(','),
    selectedAnsibleStages   : ansibleStageIds.join(','),
    requireInventory        : requireInventory,
    validateInventory       : requireInventory,
    validationChecks        : validationChecks,
    summaryLabel            : summary,
  ]
}

def applyResolvedPipelineStages() {
  def cfg = resolvePipelineStages(params.PIPELINE_STAGES, env.VALIDATION_CHECKS)
  env.USE_CREDENTIALS_USER_AWS = credentialsUserAwsEnabled() ? 'true' : 'false'
  env.AWS_USE_INSTANCE_ROLE = credentialsUserAwsEnabled() ? 'false' : 'true'
  env.RUN_VALIDATE = cfg.runValidate
  env.RUN_TERRAFORM = cfg.runTerraform
  env.RUN_ANSIBLE = cfg.runAnsible
  env.ANSIBLE_PHASES = cfg.ansiblePhases
  env.SELECTED_ANSIBLE_STAGES = cfg.selectedAnsibleStages
  env.REQUIRE_INVENTORY = cfg.requireInventory
  env.VALIDATE_INVENTORY = cfg.validateInventory
  env.VALIDATE_ANSIBLE_SYNTAX = 'false'
  env.PIPELINE_ACTION = cfg.summaryLabel
  env.VALIDATION_CHECKS = cfg.validationChecks
  env.REQUIRE_ANSIBLE = cfg.runAnsible
  env.RUN_DESTROY_STACK = cfg.runDestroyStack
  env.RUN_STARTSTOP_AUTOMATION = cfg.runStartstopAutomation
  // Terraform destroy needs the CLI + tfvars, not provision-time AWS keypair/SG pre-checks.
  env.REQUIRE_TERRAFORM = cfg.runTerraform == 'true' ? 'true' : 'false'
  env.PIPELINE_STAGES_RESOLVED = 'true'
  return cfg
}

def runAnsibleDeployPhase(String phase) {
  def phaseLabels = [
    'ecs_cleanup': 'ECS Cleanup',
    '1': 'Prerequisites',
    'portal': 'Deployment Portal',
    'monitoring': 'Monitoring Stack',
    '2': 'Identity',
    '3': 'Cloudera Manager Install',
    'cm_tls': 'CM TLS / Kerberos / LDAP',
    'cdh': 'CDH Base Cluster',
    'ecs': 'ECS Cluster',
    '8': 'ECS Post-Install Tasks',
    '7': 'ECS Data Services',
  ]
  def phaseLabel = phaseLabels[phase] ?: phase
  def phaseStatus = 'FAILED'
  echo "\n\n================ ANSIBLE PHASE START: ${phaseLabel} (${phase}) ================\n"
  try {
  writeAnsibleGroupVarsFragmentFile()
  def licenseFile = writeCmLicenseContentFile()
  if (ansibleGroupVarsYamlHasKeys(params.ANSIBLE_GROUP_VARS_YAML?.toString())) {
    def yamlCheck
    withEnv([
      "ANSIBLE_GROUP_VARS_FILE=${env.WORKSPACE}/jenkins/artifacts/ansible-group-vars-fragment.yaml",
    ]) {
      yamlCheck = sh(
        script: '''
          set -euo pipefail
          python3 jenkins/scripts/render-ansible-group-vars-override.py --validate-only /dev/null
        ''',
        returnStatus: true,
      )
    }
    if (yamlCheck != 0) {
      validationFail('ANSIBLE_GROUP_VARS_YAML must contain valid YAML as a key: value mapping')
    }
  }
  def secretEnv = []
  if (params.CM_REPO_PASSWORD) {
    def value = "${params.CM_REPO_PASSWORD}".trim()
    secretEnv << "CM_REPO_PASSWORD=${value}"
  }
  if (params.AD_JOIN_PASSWORD) {
    def value = "${params.AD_JOIN_PASSWORD}".trim()
    secretEnv << "AD_JOIN_PASSWORD=${value}"
  }
  if (params.AD_KDC_ADMIN_PASSWORD) {
    def value = "${params.AD_KDC_ADMIN_PASSWORD}".trim()
    secretEnv << "AD_KDC_ADMIN_PASSWORD=${value}"
  }
  if (params.AD_LDAP_BIND_PASSWORD) {
    def value = "${params.AD_LDAP_BIND_PASSWORD}".trim()
    secretEnv << "AD_LDAP_BIND_PASSWORD=${value}"
  }
  def prefix = """
    set -euo pipefail
    export DEPLOY_PHASE='${phase}'
    export MONITORING_STACK_ENABLED='${params.MONITORING_STACK_ENABLED}'
    export DEPLOYMENT_PORTAL_ENABLED='${params.DEPLOYMENT_PORTAL_ENABLED}'
    export ECS_DATA_SERVICES_DEPLOY_ENABLED='${params.ECS_DATA_SERVICES_DEPLOY_ENABLED}'
    export ECS_DEPLOY_CDW='${params.ECS_DEPLOY_CDW}'
    export ECS_DEPLOY_CDE='${params.ECS_DEPLOY_CDE}'
    export ECS_DEPLOY_CAI='${params.ECS_DEPLOY_CAI}'
    export ECS_DEPLOY_CAI_REGISTRY='${params.ECS_DEPLOY_CAI_REGISTRY}'
    export ECS_LDAP_ENABLED='${params.ECS_LDAP_ENABLED}'
    export ECS_LDAP_ADMIN_USER_ENABLED='${params.ECS_LDAP_ADMIN_USER_ENABLED}'
    export ECS_CLEANUP_CONFIRM='${shellEscape(params.ECS_CLEANUP_CONFIRM?.trim())}'
    export REQUIRE_INVENTORY=true
    export ANSIBLE_GROUP_VARS_FILE='${env.WORKSPACE}/jenkins/artifacts/ansible-group-vars-fragment.yaml'
    export CM_REPO_USERNAME='${shellEscape(params.CM_REPO_USERNAME?.trim())}'
    export AD_JOIN_USER='${shellEscape(params.AD_JOIN_USER?.trim())}'
    export AD_KDC_ADMIN_USER='${shellEscape(params.AD_KDC_ADMIN_USER?.trim())}'
    export AD_LDAP_BIND_DN='${shellEscape(params.AD_LDAP_BIND_DN?.trim())}'
    export LICENSE_FILE='${licenseFile ? shellEscape(licenseFile) : ''}'
    export CM_LICENSE_CONTENT_FILE='${licenseFile ? shellEscape(licenseFile) : ''}'
  """
  echo "Running Ansible DEPLOY_PHASE=${phase}"
  def runAnsiblePhase = {
    if (!secretEnv.isEmpty()) {
      withEnv(secretEnv) {
        sh prefix + './jenkins/scripts/run-ansible.sh'
      }
    } else {
      sh prefix + './jenkins/scripts/run-ansible.sh'
    }
  }
  def ecsBootstrapCredentialId =
    params.ECS_IAM_BOOTSTRAP_CREDENTIAL_ID?.toString()?.trim()
    if (ecsBootstrapCredentialId && phase in ['ecs', '7', '8']) {
      withCredentials([
        usernamePassword(
          credentialsId: ecsBootstrapCredentialId,
          usernameVariable: 'ECS_IAM_BOOTSTRAP_ACCESS_KEY_ID',
          passwordVariable: 'ECS_IAM_BOOTSTRAP_PRIVATE_KEY',
        ),
      ]) {
        runAnsiblePhase()
      }
    } else {
      runAnsiblePhase()
    }
    phaseStatus = 'SUCCESS'
  } finally {
    echo "\n================ ANSIBLE PHASE END: ${phaseLabel} (${phase}) — ${phaseStatus} ================\n\n"
  }
}

def validationFail(String message) {
  def RED_BOLD = "\u001B[1;31m"
  def RESET = "\u001B[0m"
  error "${RED_BOLD}❗ ERROR: ${message} ❗${RESET}"
}

def shellEscape(String value) {
  if (value == null) {
    return ''
  }
  return value.toString().replace('\\', '\\\\').replace("'", "'\\''")
}

def writeAnsibleGroupVarsFragmentFile() {
  def fragment = params.ANSIBLE_GROUP_VARS_YAML?.toString() ?: ''
  writeFile file: "${env.WORKSPACE}/jenkins/artifacts/ansible-group-vars-fragment.yaml", text: fragment
}

def cmLicenseContentProvided(String licenseText) {
  if (!licenseText?.trim()) {
    return false
  }
  return licenseText.split('\n').any { line ->
    def t = line.trim()
    t && !t.startsWith('#')
  }
}

def writeCmLicenseContentFile() {
  def content = params.CM_LICENSE_CONTENT?.toString() ?: ''
  if (!cmLicenseContentProvided(content)) {
    return null
  }
  def path = "${env.WORKSPACE}/jenkins/artifacts/cm-license.txt"
  writeFile file: path, text: content
  echo 'CM license content provided via Jenkins parameter (written to jenkins/artifacts/cm-license.txt).'
  return path
}

def resolveExecutionBranch() {
  def execution = params.EXECUTION_BRANCH?.trim()
  return execution ?: 'main'
}

def ansibleGroupVarsYamlHasKeys(String yamlText) {
  if (!yamlText?.trim()) {
    return false
  }
  def stripped = yamlText.replaceAll('(?m)^\\s*#.*$', '').trim()
  if (!stripped) {
    return false
  }
  return stripped.split('\n').any { line ->
    def t = line.trim()
    t && !t.startsWith('#') && t.contains(':')
  }
}

def validatePipelineInputs() {
  if (isRefreshRequested()) {
    echo 'REFRESH_JENKINSFILE=YES — skipping input validation.'
    return
  }

  def stages = effectivePipelineStages(params.PIPELINE_STAGES)
  if (stages.isEmpty()) {
    validationFail('PIPELINE_STAGES is empty. Select at least one stage checkbox, or set REFRESH_JENKINSFILE=YES to reload parameters after Jenkinsfile changes.')
  }

  def known = knownPipelineStages()
  def unknown = stages.findAll { !known.contains(it) }
  if (!unknown.isEmpty()) {
    validationFail("Unknown PIPELINE_STAGES value(s): ${unknown.join(', ')}. Valid checkboxes: ${orderedAnsibleStageIds().plus(['VALIDATE', 'TERRAFORM', 'STARTSTOP_AUTOMATION', 'DESTROY_STACK']).join(', ')} (use ECS_INSTALL not ECS-INSTALL). Run REFRESH_JENKINSFILE=YES after Jenkinsfile changes.")
  }

  def terraformSelected = stages.contains('TERRAFORM')
  def startstopSelected = stages.contains('STARTSTOP_AUTOMATION')
  def vpcMode = params.VPC_MODE?.toString()?.trim() ?: 'USE_DEFAULT'
  def sgMode = params.SG_MODE?.toString()?.trim() ?: 'CREATE_NEW'
  def missingParameters = []
  def requireParameter = { String name, boolean required, String condition ->
    if (required && !params."${name}"?.toString()?.trim()) {
      missingParameters << "${name} (${condition})"
    }
  }

  requireParameter(
    'CREDENTIALS_USER',
    (terraformSelected || startstopSelected) && isParamEnabled(params.USE_CREDENTIALS_USER_AWS),
    'required when USE_CREDENTIALS_USER_AWS=true'
  )
  requireParameter(
    'EXISTING_SG_NAME',
    terraformSelected && sgMode == 'USE_EXISTING',
    'required when SG_MODE=USE_EXISTING'
  )
  requireParameter(
    'VPC_CIDR_BLOCK',
    terraformSelected && vpcMode == 'CREATE_NEW',
    'required when VPC_MODE=CREATE_NEW'
  )
  requireParameter(
    'VPC_AZS',
    terraformSelected && vpcMode == 'CREATE_NEW',
    'required when VPC_MODE=CREATE_NEW'
  )
  requireParameter(
    'VPC_PUBLIC_SUBNETS_CIDR',
    terraformSelected && vpcMode == 'CREATE_NEW',
    'required when VPC_MODE=CREATE_NEW'
  )
  requireParameter(
    'VPC_PRIVATE_SUBNETS_CIDR',
    terraformSelected && vpcMode == 'CREATE_NEW' && isParamEnabled(params.ENABLE_NAT_GATEWAY),
    'required when VPC_MODE=CREATE_NEW and ENABLE_NAT_GATEWAY=true'
  )
  requireParameter(
    'ALLOWED_CIDRS',
    terraformSelected && sgMode == 'CREATE_NEW' && !isParamEnabled(params.ALLOW_ALL),
    'required when SG_MODE=CREATE_NEW and ALLOW_ALL=false'
  )
  if (!missingParameters.isEmpty()) {
    validationFail(
      'Missing required Jenkins parameter(s): ' + missingParameters.join(', ') + '.'
    )
  }

  if (
    terraformSelected
    && sgMode == 'CREATE_NEW'
    && !isParamEnabled(params.ALLOW_ALL)
    && params.ALLOWED_CIDRS?.toString()?.replaceAll(/\s+/, '') == '[]'
  ) {
    validationFail(
      'ALLOWED_CIDRS must contain at least one source CIDR when ' +
      'SG_MODE=CREATE_NEW and ALLOW_ALL=false.'
    )
  }

  if (
    terraformSelected
    && vpcMode == 'CREATE_NEW'
    && params.VPC_AZS?.toString()?.replaceAll(/\s+/, '') == '[]'
  ) {
    validationFail('VPC_AZS must contain at least one availability zone when VPC_MODE=CREATE_NEW.')
  }

  if (
    terraformSelected
    && vpcMode == 'CREATE_NEW'
    && params.VPC_PUBLIC_SUBNETS_CIDR?.toString()?.replaceAll(/\s+/, '') == '[]'
  ) {
    validationFail('VPC_PUBLIC_SUBNETS_CIDR must contain at least one subnet when VPC_MODE=CREATE_NEW.')
  }

  if (
    terraformSelected
    && vpcMode == 'CREATE_NEW'
    && isParamEnabled(params.ENABLE_NAT_GATEWAY)
    && params.VPC_PRIVATE_SUBNETS_CIDR?.toString()?.replaceAll(/\s+/, '') == '[]'
  ) {
    validationFail(
      'VPC_PRIVATE_SUBNETS_CIDR must contain at least one subnet when ' +
      'VPC_MODE=CREATE_NEW and ENABLE_NAT_GATEWAY=true.'
    )
  }

  def selectedDataServices = [
    CDW: isParamEnabled(params.ECS_DEPLOY_CDW),
    CDE: isParamEnabled(params.ECS_DEPLOY_CDE),
    CAI: isParamEnabled(params.ECS_DEPLOY_CAI),
    CAI_REGISTRY: isParamEnabled(params.ECS_DEPLOY_CAI_REGISTRY),
  ].findAll { name, selected -> selected }.keySet().toList()
  def dataServicesEnabled = isParamEnabled(params.ECS_DATA_SERVICES_DEPLOY_ENABLED)
  if (stages.contains('ECS_DATA_SERVICES')) {
    if (dataServicesEnabled && selectedDataServices.isEmpty()) {
      validationFail(
        'ECS_DATA_SERVICES_DEPLOY_ENABLED=true requires at least one of ' +
        'ECS_DEPLOY_CDW, ECS_DEPLOY_CDE, ECS_DEPLOY_CAI, or ECS_DEPLOY_CAI_REGISTRY.'
      )
    }
    if (!dataServicesEnabled && !selectedDataServices.isEmpty()) {
      validationFail(
        'Selected ECS Data Services require ECS_DATA_SERVICES_DEPLOY_ENABLED=true: ' +
        selectedDataServices.join(', ') + '.'
      )
    }
  } else if (dataServicesEnabled || !selectedDataServices.isEmpty()) {
    echo 'INFO: Ignoring ECS Data Services deployment parameters because ECS_DATA_SERVICES is not selected.'
  }

  if (
    stages.contains('ECS_CLEANUP')
    && !isParamEnabled(params.DRY_RUN)
    && params.ECS_CLEANUP_CONFIRM?.toString()?.trim() != 'DELETE-ECS-CLUSTER-DATA'
  ) {
    validationFail(
      'ECS_CLEANUP requires ECS_CLEANUP_CONFIRM=DELETE-ECS-CLUSTER-DATA. ' +
      'Use DRY_RUN=true for a preview without deletion.'
    )
  }

  if (stages.contains('STARTSTOP_AUTOMATION')) {
    def deployScript = isParamEnabled(params.EC2_STARTSTOP_DEPLOY_SCRIPT)
    def runScript = isParamEnabled(env.EC2_STARTSTOP_RUN_SCRIPT)
    if (!deployScript && !runScript) {
      validationFail(
        'STARTSTOP_AUTOMATION requires EC2_STARTSTOP_DEPLOY_SCRIPT to be enabled.'
      )
    }
    def op = env.EC2_STARTSTOP_OPERATION?.trim()?.toLowerCase() ?: 'describe'
    if (!op in ['start', 'stop', 'describe']) {
      validationFail("Internal EC2_STARTSTOP_OPERATION must be start, stop, or describe (got '${env.EC2_STARTSTOP_OPERATION}').")
    }
    def groups = env.EC2_STARTSTOP_GROUPS?.trim() ?: ''
    if (runScript && op in ['start', 'stop'] && !groups) {
      validationFail('EC2_STARTSTOP_GROUPS is required for start/stop when EC2_STARTSTOP_RUN_SCRIPT is enabled (comma-separated Terraform instance_groups keys / EC2 tag Group).')
    }
    if (runScript && op in ['start', 'stop'] && groups) {
      def forbidden = ['ipa_server']
      def picked = groups.split(',').collect { it.trim() }.findAll { it }
      def blocked = picked.findAll { forbidden.contains(it) }
      if (!blocked.isEmpty()) {
        validationFail(
          "EC2_STARTSTOP_GROUPS must not include ${blocked.join(', ')} for start/stop (FreeIPA/controller host). " +
          'Use worker/manager groups (e.g. pvcbase_worker, pvcecs_worker). ENVIRONMENT must match EC2 tag environment (not the Jenkins default development unless that is your workspace).'
        )
      }
    }
    if (op == 'stop' && runScript && !isParamEnabled(params.DRY_RUN) && !isParamEnabled(env.EC2_STARTSTOP_CONFIRM)) {
      validationFail(
        'STARTSTOP_AUTOMATION with EC2_STARTSTOP_OPERATION=stop requires EC2_STARTSTOP_CONFIRM=true ' +
        '(manual stop on ipaserver still prompts interactively for yes).'
      )
    }
  }

  if (stages.contains('DESTROY_STACK')) {
    if (stages.contains('TERRAFORM')) {
      echo 'WARN: PIPELINE_STAGES includes both TERRAFORM and DESTROY_STACK — provision runs first, destroy runs last in this build.'
    }
  }

  def rawStages = parseSelectedStages(params.PIPELINE_STAGES)
  def legacy = rawStages.findAll { pipelineStageAliases().containsKey(it.trim().toUpperCase()) }
  if (!legacy.isEmpty()) {
    echo "WARN: Legacy PIPELINE_STAGES token(s) ${legacy.join(', ')} → ${legacy.collect { normalizePipelineStageToken(it) }.join(', ')}"
  }

  def awsRegionRegex = /^(us|eu|ap|sa|ca|me|af|il|cn|us-gov)-[a-z]+-\d{1}$/
  def envNameRegex = /^[a-zA-Z][a-zA-Z0-9-]{2,31}$/
  def amiRegex = /^ami-[a-z0-9]+$/
  def instanceTypeRegex = /^[a-z][0-9]+[a-z]?\.[a-z0-9]+$/
  def emailRegex = /^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/

  def region = params.AWS_REGION?.trim()
  if (region && !region.matches(awsRegionRegex)) {
    validationFail("AWS_REGION '${region}' is not a valid AWS region (e.g. ap-southeast-1).")
  }

  def environmentName = params.ENVIRONMENT?.trim()
  if (environmentName && !environmentName.matches(envNameRegex)) {
    validationFail("ENVIRONMENT '${environmentName}' must be 3-32 chars, start with a letter, and use only letters, digits, or hyphens.")
  }

  def owner = params.OWNER?.trim()
  if (owner && owner.length() > 64) {
    validationFail('OWNER must be 64 characters or fewer.')
  }

  if (stages.contains('TERRAFORM') || stages.contains('DESTROY_STACK') || stages.any { it in orderedAnsibleStageIds() }) {
    if (!owner) {
      echo 'WARN: OWNER not set in Jenkins UI — must be present in tfvars or validation will fail later.'
    }
  }

  if (stages.contains('TERRAFORM')) {
    echo "Terraform infra: VPC_MODE=${vpcMode}, SG_MODE=${sgMode}, CREATE_EIP=${params.CREATE_EIP}"
    if (vpcMode == 'CREATE_NEW') {
      def cidr = params.VPC_CIDR_BLOCK?.trim()
      if (!cidr || !cidr.matches(/^\\d+\\.\\d+\\.\\d+\\.\\d+\\/\\d+$/)) {
        validationFail("VPC_CIDR_BLOCK '${cidr}' is invalid for VPC_MODE=CREATE_NEW (expected e.g. 172.16.0.0/16).")
      }
      if (sgMode == 'USE_EXISTING') {
        echo 'WARN: VPC_MODE=CREATE_NEW + SG_MODE=USE_EXISTING — EXISTING_SG_NAME must be a security group already in that new VPC (or use sg-id after VPC exists). First deploy in a new VPC: prefer SG_MODE=CREATE_NEW.'
      }
    }
    if (vpcMode == 'USE_DEFAULT' && sgMode == 'USE_EXISTING') {
      echo 'INFO: USE_DEFAULT + USE_EXISTING — SG name is resolved in the account default VPC; validation checks SG exists there when TFVARS/AWS pre-check runs.'
    }
  }

  def ami = params.AMI_ID?.trim()
  if (ami && !ami.matches(amiRegex)) {
    validationFail("AMI_ID '${ami}' is invalid (expected format: ami-xxxxxxxx).")
  }

  def countParams = [
    'CLDR_MNGR_COUNT', 'CLDR_MNGR_VOLUME_SIZE',
    'IPA_SERVER_COUNT', 'PVCBASE_MASTER_COUNT', 'PVCBASE_WORKER_COUNT',
    'PVCECS_MASTER_COUNT', 'PVCECS_WORKER_COUNT',
  ]
  countParams.each { name ->
    def val = params."${name}"?.trim()
    if (val) {
      if (!val.isInteger()) {
        validationFail("${name} must be a positive integer when set (got '${val}').")
      }
      if (val.toInteger() < 1) {
        validationFail("${name} must be >= 1 when set.")
      }
    }
  }

  def typeParams = [
    'CLDR_MNGR_INSTANCE_TYPE', 'IPA_SERVER_INSTANCE_TYPE',
    'PVCBASE_MASTER_INSTANCE_TYPE', 'PVCBASE_WORKER_INSTANCE_TYPE',
    'PVCECS_MASTER_INSTANCE_TYPE', 'PVCECS_WORKER_INSTANCE_TYPE',
  ]
  typeParams.each { name ->
    def val = params."${name}"?.trim()
    if (val && !val.matches(instanceTypeRegex)) {
      validationFail("${name} '${val}' does not look like a valid EC2 instance type (e.g. m6a.4xlarge).")
    }
  }

  def branch = resolveExecutionBranch()
  if (!branch) {
    validationFail('EXECUTION_BRANCH cannot be empty.')
  }
  if (branch.contains(' ') || branch.contains('..')) {
    validationFail("EXECUTION_BRANCH '${branch}' contains invalid characters.")
  }

  def tfvarsPath = params.TFVARS_FILE?.trim()
  if (tfvarsPath && (tfvarsPath.contains('..') || tfvarsPath.startsWith('/'))) {
    validationFail("TFVARS_FILE must be a relative path within the workspace (got '${tfvarsPath}').")
  }

  def email = params.NOTIFICATION_EMAIL?.trim()
  def checks = env.VALIDATION_CHECKS?.toString() ?: defaultValidationChecks()
  if (email && checks.contains('EMAIL_FORMAT') && !email.matches(emailRegex)) {
    validationFail("NOTIFICATION_EMAIL '${email}' is not a valid email address.")
  }

  if (stages.contains('ECS_INSTALL') && !stages.contains('CDH_INSTALL') && !stages.contains('CM_TLS_KRB_LDAP') && !stages.contains('TERRAFORM')) {
    echo 'WARN: ECS_INSTALL without CDH_INSTALL — ensure base cluster already exists.'
  }
  if (stages.contains('ECS_DATA_SERVICES') && !stages.contains('ECS_INSTALL')) {
    echo 'INFO: ECS_DATA_SERVICES runs playbook 34 only — ensure the ECS cluster is already healthy.'
  }
  if (stages.contains('ECS_POST_INSTALL_TASKS') && !stages.contains('ECS_INSTALL')) {
    echo 'INFO: ECS_POST_INSTALL_TASKS requires an existing ECS cluster with a reachable Management Console.'
  }
  if (stages.contains('CM_INSTALL') && !stages.contains('PREREQS') && !stages.contains('TERRAFORM')) {
    echo 'WARN: CM_INSTALL without PREREQS — ensure prerequisites were applied previously.'
  }
  if (stages.contains('MONITORING') && !stages.contains('PORTAL')) {
    echo 'WARN: MONITORING without PORTAL — ensure 10_setup_deployment_portal.yml ran previously.'
  }
  if (stages.contains('CM_TLS_KRB_LDAP') && !stages.contains('CM_INSTALL')) {
    echo 'WARN: CM_TLS_KRB_LDAP without CM_INSTALL — the target must already have PostgreSQL and Cloudera Manager installed.'
  }
  if (stages.contains('CDH_INSTALL') && !stages.contains('CM_INSTALL')) {
    echo 'WARN: CDH_INSTALL without CM_INSTALL — the target must already have PostgreSQL and Cloudera Manager installed.'
  }
  if (stages.contains('CM_INSTALL')) {
    if (!params.CM_REPO_USERNAME?.trim()) {
      validationFail('CM_REPO_USERNAME is required when CM_INSTALL is selected.')
    }
    if (!env.CM_REPO_PASSWORD?.trim()) {
      validationFail('CM_REPO_PASSWORD is required when CM_INSTALL is selected.')
    }
    if (!cmLicenseContentProvided(params.CM_LICENSE_CONTENT?.toString() ?: '')) {
      validationFail('CM_LICENSE_CONTENT is required when CM_INSTALL is selected; paste the complete license file content.')
    }
  }
  if (stages.contains('TERRAFORM') && stages.any { it in orderedAnsibleStageIds() } && params.DRY_RUN) {
    echo 'INFO: DRY_RUN applies to both Terraform plan and Ansible check mode in this build.'
  }

  echo "Input validation passed for stages: ${stages.join(', ')}"
}

def archivePipelineArtifacts() {
  def patterns = [
    'jenkins/artifacts/build-summary.txt',
    'jenkins/artifacts/cm-access.txt',
    'jenkins/artifacts/access-urls.txt',
    'jenkins/artifacts/ca-bundles.txt',
    'jenkins/artifacts/*.crt',
    'jenkins/artifacts/cm-ipa-ca-bundle.pem',
    'jenkins/artifacts/inventory.ini',
    'jenkins/artifacts/terraform-*.log',
    'jenkins/artifacts/ansible-*.log',
    'jenkins/artifacts/validate-*.log',
    'jenkins/artifacts/error-summary.txt',
    'jenkins/artifacts/terraform-state-summary.json',
    'jenkins/artifacts/*.pem',
    'ansible-playbooks/inventory.ini',
  ].join(',')
  archiveArtifacts artifacts: patterns, allowEmptyArchive: true, fingerprint: true
}

def sendPipelineEmail(String buildResult) {
  def mailTo = [
    env.MAIL_TO?.trim(),
    env.BUILD_USER_EMAIL?.trim(),
  ].findAll { it }.collect { it.toLowerCase() }.unique().join(',')

  if (!mailTo) {
    echo 'No notification recipient or BUILD_USER_EMAIL — skipping email.'
    return
  }

  def result = (buildResult ?: env.BUILD_RESULT ?: 'FAILURE').trim().toUpperCase()
  def success = result == 'SUCCESS'
  def unstable = result == 'UNSTABLE'
  def statusIcon = success ? '✅' : (unstable ? '⚠️' : '❌')
  def statusText = success ? 'Completed Successfully' : (unstable ? 'Completed (Unstable)' : 'Failed')
  def color = success ? '#4CAF50' : (unstable ? '#FB8C00' : '#E53935')

  sh '''
    ./jenkins/scripts/build-access-urls.sh || true
  '''

  def errorBlock = ''
  if (result == 'FAILURE') {
    def err = (currentBuild.description ?: env.ERROR_MESSAGE ?: 'See attached logs.').replace('\n', '<br/>')
    errorBlock = """
      <h4 style="color:${color};">Error Summary</h4>
      <pre style="background:#fff3f3;padding:12px;border:1px solid #ffcdd2;white-space:pre-wrap;">${err}</pre>
    """
  }

  def summaryFile = "${env.WORKSPACE}/jenkins/artifacts/build-summary.txt"
  def summaryText = fileExists(summaryFile) ? readFile(summaryFile).take(8000)
    .replace('&', '&amp;')
    .replace('<', '&lt;')
    .replace('>', '&gt;')
    .replace('\n', '<br/>') : 'n/a'
  def stageInfo = env.PIPELINE_ACTION ?: params.PIPELINE_STAGES ?: 'n/a'
  def phaseInfo = env.ANSIBLE_PHASES ?: 'n/a'

  def attachmentList = []
  ['build-summary.txt', 'cm-access.txt', 'access-urls.txt', 'ca-bundles.txt', 'cm-ipa-ca-bundle.pem', "terraform-${env.BUILD_NUMBER}.log", 'inventory.ini', 'error-summary.txt'].each { name ->
    if (fileExists("${env.WORKSPACE}/jenkins/artifacts/${name}")) {
      attachmentList << "jenkins/artifacts/${name}"
    }
  }
  def phaseLogs = sh(
    script: "ls ${env.WORKSPACE}/jenkins/artifacts/ansible-${env.BUILD_NUMBER}-phase*.log 2>/dev/null || true",
    returnStdout: true
  ).trim()
  if (phaseLogs) {
    phaseLogs.split('\n').each { path ->
      def rel = path.replace("${env.WORKSPACE}/", '')
      if (rel) {
        attachmentList << rel
      }
    }
  }
  if (fileExists("${env.WORKSPACE}/ansible-playbooks/inventory.ini")) {
    attachmentList << 'ansible-playbooks/inventory.ini'
  }
  def pemFiles = sh(
    script: "ls ${env.WORKSPACE}/jenkins/artifacts/*.pem 2>/dev/null || true",
    returnStdout: true
  ).trim()
  if (pemFiles) {
    pemFiles.split('\n').each { path ->
      def rel = path.replace("${env.WORKSPACE}/", '')
      if (rel) {
        attachmentList << rel
      }
    }
  }
  def caFiles = sh(
    script: "ls ${env.WORKSPACE}/jenkins/artifacts/*.crt 2>/dev/null || true",
    returnStdout: true
  ).trim()
  if (caFiles) {
    caFiles.split('\n').each { caPath ->
      def caRel = caPath.replace("${env.WORKSPACE}/", '')
      if (caRel) {
        attachmentList << caRel
      }
    }
  }

  def cmAccessFile = "${env.WORKSPACE}/jenkins/artifacts/cm-access.txt"
  def cmAccessHtml = ''
  if (fileExists(cmAccessFile)) {
    def cmText = readFile(cmAccessFile).take(4000)
      .replace('&', '&amp;')
      .replace('<', '&lt;')
      .replace('>', '&gt;')
    cmAccessHtml = """
    <h4 style="color:#1565C0;">SSH &amp; Cloudera Manager Access</h4>
    <pre style="background:#e3f2fd;padding:12px;border:1px solid #90caf9;white-space:pre-wrap;font-size:13px;">${cmText}</pre>
    """
  }

  def accessUrlsFile = "${env.WORKSPACE}/jenkins/artifacts/access-urls.txt"
  def accessUrlsHtml = ''
  if (fileExists(accessUrlsFile)) {
    sh """
      set +e
      urls='${accessUrlsFile}'
      if grep -qE '(\\\\n|"msg"[[:space:]]*:)' "\$urls" 2>/dev/null; then
        python3 '${env.WORKSPACE}/jenkins/scripts/extract-ansible-access-urls.py' --normalize "\$urls" > "\${urls}.clean" \\
          && mv "\${urls}.clean" "\$urls"
      fi
      set -e
    """
    def urlText = readFile(accessUrlsFile).take(6000)
      .replaceAll('\u001B\\[[0-9;]*[a-zA-Z]', '')
      .replaceAll('\u001B\\][^\u0007]*(\u0007|\u001B\\\\)', '')
      .replace('&', '&amp;')
      .replace('<', '&lt;')
      .replace('>', '&gt;')
      .replace('\\n', '\n')
    accessUrlsHtml = """
    <h4 style="color:#2E7D32;">Portal, IPA (Caddy), CM &amp; Monitoring URLs</h4>
    <pre style="background:#e8f5e9;padding:12px;border:1px solid #a5d6a7;white-space:pre-wrap;font-size:13px;">${urlText}</pre>
    """
  } else {
    accessUrlsHtml = '''
    <h4 style="color:#2E7D32;">Portal, IPA (Caddy), CM &amp; Monitoring URLs</h4>
    <p style="background:#fff8e1;padding:12px;border:1px solid #ffe082;font-size:13px;">
      URLs were not generated (no inventory yet or PORTAL/TERRAFORM did not run).
      After deploy, see <code>jenkins/artifacts/access-urls.txt</code> or grep Ansible logs for <code>CDP_ACCESS_URLS_BEGIN</code>.
    </p>
    '''
  }

  emailext(
    to: mailTo,
    subject: "${statusIcon} Jenkins ${statusText}: ${env.JOB_NAME} [${env.BUILD_NUMBER}] — ${stageInfo}",
    mimeType: 'text/html',
    attachmentsPattern: attachmentList.unique().join(','),
    body: """
<!DOCTYPE html>
<html>
<head><meta charset="UTF-8"/></head>
<body style="font-family:Arial,sans-serif;color:#333;">
  <div style="border:1px solid #e0e0e0;padding:16px;border-radius:8px;background:#f9f9f9;">
    <h3 style="color:${color};">${statusIcon} CDP On-Prem Automation — ${statusText}</h3>
    <table style="border-collapse:collapse;width:100%;">
      <tr><th style="text-align:left;padding:8px;border:1px solid #ddd;background:#f2f2f2;">Job</th><td style="padding:8px;border:1px solid #ddd;">${env.JOB_NAME}</td></tr>
      <tr><th style="text-align:left;padding:8px;border:1px solid #ddd;background:#f2f2f2;">Build</th><td style="padding:8px;border:1px solid #ddd;">#${env.BUILD_NUMBER}</td></tr>
      <tr><th style="text-align:left;padding:8px;border:1px solid #ddd;background:#f2f2f2;">Stages</th><td style="padding:8px;border:1px solid #ddd;">${stageInfo} (ansible phases: ${phaseInfo}, dry-run=${params.DRY_RUN})</td></tr>
      <tr><th style="text-align:left;padding:8px;border:1px solid #ddd;background:#f2f2f2;">Build URL</th><td style="padding:8px;border:1px solid #ddd;"><a href="${env.BUILD_URL}">${env.BUILD_URL}</a></td></tr>
      <tr><th style="text-align:left;padding:8px;border:1px solid #ddd;background:#f2f2f2;">Triggered by</th><td style="padding:8px;border:1px solid #ddd;">${env.BUILD_USER ?: 'n/a'}</td></tr>
    </table>
    ${errorBlock}
    ${cmAccessHtml}
    ${accessUrlsHtml}
    <h4>Deployment Summary</h4>
    <pre style="background:#fff;padding:12px;border:1px solid #ddd;white-space:pre-wrap;">${summaryText}</pre>
    <p style="font-size:12px;color:#777;">Attached when available: SSH private key (*.pem), cm-access.txt, access-urls.txt, build summary, inventory, stage logs.</p>
  </div>
</body>
</html>
"""
  )
}
