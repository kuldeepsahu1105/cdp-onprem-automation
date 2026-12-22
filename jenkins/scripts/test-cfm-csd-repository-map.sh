#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

ansible-playbook -i localhost, -c local /dev/stdin \
  -e "repo_root=${repo_root}" <<'YAML'
---
- hosts: localhost
  gather_facts: false
  vars:
    cm_repo_public_base_url: https://archive.cloudera.com/p
    cfm_version: 2.1.7.3004
    cdv_version: 8.0.7
    cm_parcel_repo_include_cdv_parcel: false
    cm_parcel_repo_include_cfm_parcel: true
    cm_parcel_csd_respect_service_toggles: false
    csd_redhat_repo: auto
  tasks:
    - name: Render RHEL 8 CFM parcel repository
      ansible.builtin.set_fact:
        rhel8_repos: >-
          {{
            lookup(
              'template',
              repo_root + '/ansible-playbooks/templates/scm_csd_parcel_repo_urls.j2'
            ) | from_yaml
          }}
      vars:
        ansible_distribution_major_version: "8"

    - name: Render RHEL 9 CFM parcel repository
      ansible.builtin.set_fact:
        rhel9_repos: >-
          {{
            lookup(
              'template',
              repo_root + '/ansible-playbooks/templates/scm_csd_parcel_repo_urls.j2'
            ) | from_yaml
          }}
      vars:
        ansible_distribution_major_version: "9"

    - name: Render RHEL 10 CFM parcel repository
      ansible.builtin.set_fact:
        rhel10_repos: >-
          {{
            lookup(
              'template',
              repo_root + '/ansible-playbooks/templates/scm_csd_parcel_repo_urls.j2'
            ) | from_yaml
          }}
      vars:
        ansible_distribution_major_version: "10"

    - name: Preserve RHEL 8 and 9 while mapping RHEL 10 to compatible artifacts
      ansible.builtin.assert:
        that:
          - "rhel8_repos == ['https://archive.cloudera.com/p/cfm2/2.1.7.3004/redhat8/yum/tars/parcel']"
          - "rhel9_repos == ['https://archive.cloudera.com/p/cfm2/2.1.7.3004/redhat9/yum/tars/parcel']"
          - "rhel10_repos == ['https://archive.cloudera.com/p/cfm2/2.1.7.3004/redhat9/yum/tars/parcel']"
YAML

echo "CFM CSD repository mapping checks passed"
