#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

ansible-playbook -i localhost, -c local /dev/stdin \
  -e "repo_root=${repo_root}" <<'YAML'
---
- hosts: localhost
  gather_facts: false
  vars_files:
    - "{{ repo_root }}/ansible-playbooks/group_vars/all.yml"
  tasks:
    - name: Resolve RHEL 10 package map
      ansible.builtin.set_fact:
        rhel10_packages: "{{ os_vars.RedHat }}"
      vars:
        ansible_os_family: RedHat
        ansible_distribution_major_version: "10"
        ansible_architecture: x86_64
        ansible_facts:
          pkg_mgr: dnf

    - name: Verify RHEL 10 package substitutions
      ansible.builtin.assert:
        that:
          - "'plocate' in rhel10_packages.prereq_packages"
          - "'mlocate' not in rhel10_packages.prereq_packages"
          - "'libpq' in rhel10_packages.prereq_packages"
          - "'postgresql-libs' not in rhel10_packages.prereq_packages"
          - "'unzip' in rhel10_packages.prereq_packages"
          - "rhel10_packages.python_packages == ['python3', 'python3-pip', 'python3-devel']"
          - "rhel10_packages.python_executable == 'python3'"
          - "rhel10_packages.pip_executable == 'pip3'"
          - "rhel10_packages.pkg_utils == 'yum-utils'"
          - "'ipa-client' in rhel10_packages.freeipa_client_packages"
          - "'freeipa-client' not in rhel10_packages.freeipa_client_packages"
          - "'java-21-openjdk' in rhel10_packages.java_packages"
          - "'java-21-openjdk-devel' in rhel10_packages.java_packages"

    - name: Resolve RHEL 9 package map
      ansible.builtin.set_fact:
        rhel9_packages: "{{ os_vars.RedHat }}"
      vars:
        ansible_os_family: RedHat
        ansible_distribution_major_version: "9"
        ansible_architecture: x86_64
        ansible_facts:
          pkg_mgr: dnf

    - name: Preserve RHEL 8 and 9 package behavior
      ansible.builtin.assert:
        that:
          - "'mlocate' in rhel9_packages.prereq_packages"
          - "'postgresql-libs' in rhel9_packages.prereq_packages"
          - "'unzip' in rhel9_packages.prereq_packages"
          - "'python3-setuptools' not in rhel9_packages.prereq_packages"
          - "rhel9_packages.python_packages == ['python3.11', 'python3.11-pip', 'python3.11-devel']"
          - "rhel9_packages.python_executable == 'python3.11'"
          - "rhel9_packages.pip_executable == 'pip3.11'"
          - "rhel9_packages.pkg_utils == 'dnf-utils'"
          - "'freeipa-client' in rhel9_packages.freeipa_client_packages"

    - name: Resolve RHEL 8 package map
      ansible.builtin.set_fact:
        rhel8_packages: "{{ os_vars.RedHat }}"
      vars:
        ansible_os_family: RedHat
        ansible_distribution_major_version: "8"
        ansible_architecture: x86_64
        ansible_facts:
          pkg_mgr: dnf

    - name: Preserve RHEL 8 package behavior
      ansible.builtin.assert:
        that:
          - "'mlocate' in rhel8_packages.prereq_packages"
          - "'plocate' not in rhel8_packages.prereq_packages"
          - "'postgresql-libs' in rhel8_packages.prereq_packages"
          - "'python3-setuptools' not in rhel8_packages.prereq_packages"
          - "rhel8_packages.python_packages == ['python3.11', 'python3.11-pip', 'python3.11-devel']"
          - "rhel8_packages.python_executable == 'python3.11'"
          - "rhel8_packages.pip_executable == 'pip3.11'"
          - "rhel8_packages.pkg_utils == 'dnf-utils'"
          - "'freeipa-client' in rhel8_packages.freeipa_client_packages"
YAML

echo "RHEL package-map checks passed"
