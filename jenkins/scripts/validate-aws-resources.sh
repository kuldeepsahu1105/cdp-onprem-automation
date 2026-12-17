#!/usr/bin/env bash
# Pre-Terraform checks: existing key pair and security group in AWS.
set -euo pipefail

is_enabled() {
  case "${1:-false}" in
    1|true|yes|TRUE|YES|on|ON) return 0 ;;
    *) return 1 ;;
  esac
}

validate_aws_resources() {
  local region="${AWS_REGION:-ap-southeast-1}"
  local vpc_id

  if ! is_enabled "${REQUIRE_TERRAFORM:-false}"; then
    return 0
  fi

  if is_enabled "${CREATE_KEYPAIR:-false}"; then
    printf '[validate-aws] Skipping key pair check (create_keypair=true)\n'
  else
    [[ -n "${EXISTING_KEYPAIR_NAME:-}" ]] || {
      printf '[validate-aws] ERROR: EXISTING_KEYPAIR_NAME is empty and create_keypair=false\n' >&2
      return 1
    }
    if ! aws ec2 describe-key-pairs \
      --region "$region" \
      --key-names "${EXISTING_KEYPAIR_NAME}" \
      --output text >/dev/null 2>&1; then
      printf '[validate-aws] ERROR: EC2 key pair not found in %s: %s\n' "$region" "${EXISTING_KEYPAIR_NAME}" >&2
      printf '[validate-aws] Hint: set create_keypair=true in tfvars or fix existing_keypair_name\n' >&2
      return 1
    fi
    printf '[validate-aws] OK key pair: %s (%s)\n' "${EXISTING_KEYPAIR_NAME}" "$region"
  fi

  if is_enabled "${CREATE_NEW_SG:-false}"; then
    printf '[validate-aws] Skipping security group check (create_new_sg=true)\n'
  else
    [[ -n "${EXISTING_SG_NAME:-}" ]] || {
      printf '[validate-aws] ERROR: EXISTING_SG_NAME is empty and create_new_sg=false\n' >&2
      return 1
    }

    if [[ "${EXISTING_SG_NAME}" =~ ^sg- ]]; then
      if ! aws ec2 describe-security-groups \
        --region "$region" \
        --group-ids "${EXISTING_SG_NAME}" \
        --output text >/dev/null 2>&1; then
        printf '[validate-aws] ERROR: security group ID not found in %s: %s\n' "$region" "${EXISTING_SG_NAME}" >&2
        return 1
      fi
      printf '[validate-aws] OK security group ID: %s (%s)\n' "${EXISTING_SG_NAME}" "$region"
    elif is_enabled "${CREATE_VPC:-false}"; then
      printf '[validate-aws] WARN: cannot verify SG name %s without deployed VPC — Terraform will resolve by name\n' "${EXISTING_SG_NAME}"
    else
      vpc_id="$(aws ec2 describe-vpcs \
        --region "$region" \
        --filters Name=isDefault,Values=true \
        --query 'Vpcs[0].VpcId' \
        --output text 2>/dev/null || true)"
      if [[ -z "$vpc_id" || "$vpc_id" == "None" ]]; then
        printf '[validate-aws] WARN: default VPC not found — skipping SG name check for %s\n' "${EXISTING_SG_NAME}"
      else
        if ! aws ec2 describe-security-groups \
          --region "$region" \
          --filters "Name=group-name,Values=${EXISTING_SG_NAME}" "Name=vpc-id,Values=${vpc_id}" \
          --query 'SecurityGroups[0].GroupId' \
          --output text 2>/dev/null | grep -q '^sg-'; then
          printf '[validate-aws] ERROR: security group name not found in %s VPC %s: %s\n' "$region" "$vpc_id" "${EXISTING_SG_NAME}" >&2
          printf '[validate-aws] Hint: set Jenkins SG_MODE=CREATE_NEW, or EXISTING_SG_NAME to a valid sg-id/name\n' >&2
          return 1
        fi
        printf '[validate-aws] OK security group name: %s (vpc=%s, region=%s)\n' "${EXISTING_SG_NAME}" "$vpc_id" "$region"
      fi
    fi
  fi

  validate_ipaserver_startstop_iam_permissions
}

validate_ipaserver_startstop_iam_permissions() {
  local caller_arn principal_arn account_id role_name role_arn profile_arn
  local denied role_denied pass_role_denied profile_denied
  local -a role_actions=(
    iam:CreateRole
    iam:GetRole
    iam:GetRolePolicy
    iam:ListRolePolicies
    iam:PutRolePolicy
    iam:TagRole
  )
  local -a profile_actions=(
    iam:AddRoleToInstanceProfile
    iam:CreateInstanceProfile
    iam:GetInstanceProfile
    iam:TagInstanceProfile
  )

  if ! is_enabled "${IPASERVER_EC2_STARTSTOP_IAM_ENABLED:-true}"; then
    printf '[validate-aws] Skipping ipaserver start/stop IAM check (disabled)\n'
    return 0
  fi

  caller_arn="$(aws sts get-caller-identity --query Arn --output text 2>/dev/null || true)"
  principal_arn="$caller_arn"
  if [[ "$caller_arn" =~ ^arn:aws:sts::([0-9]+):assumed-role/([^/]+)/ ]]; then
    principal_arn="arn:aws:iam::${BASH_REMATCH[1]}:role/${BASH_REMATCH[2]}"
  fi

  if [[ ! "$principal_arn" =~ ^arn:aws:iam::[0-9]+:(user|role)/ ]]; then
    printf '[validate-aws] ERROR: cannot simulate Terraform IAM permissions for caller: %s\n' "${caller_arn:-unknown}" >&2
    return 1
  fi

  account_id="$(cut -d: -f5 <<<"$principal_arn")"
  role_name="${ENVIRONMENT:-development}-ipaserver-ec2-ss"
  role_arn="arn:aws:iam::${account_id}:role/${role_name}"
  profile_arn="arn:aws:iam::${account_id}:instance-profile/${role_name}"

  if ! role_denied="$(aws iam simulate-principal-policy \
    --policy-source-arn "$principal_arn" \
    --action-names "${role_actions[@]}" \
    --resource-arns "$role_arn" \
    --query "EvaluationResults[?EvalDecision!='allowed'].[EvalActionName,EvalDecision]" \
    --output text 2>/dev/null)"; then
    printf '[validate-aws] ERROR: unable to verify IAM permissions for %s using iam:SimulatePrincipalPolicy\n' "$principal_arn" >&2
    printf '[validate-aws] Required role actions: %s\n' "${role_actions[*]}" >&2
    printf '[validate-aws] Grant iam:SimulatePrincipalPolicy or use credentials that can create/manage/pass the role.\n' >&2
    return 1
  fi

  if ! profile_denied="$(aws iam simulate-principal-policy \
    --policy-source-arn "$principal_arn" \
    --action-names "${profile_actions[@]}" \
    --resource-arns "$profile_arn" \
    --query "EvaluationResults[?EvalDecision!='allowed'].[EvalActionName,EvalDecision]" \
    --output text 2>/dev/null)"; then
    printf '[validate-aws] ERROR: unable to verify IAM instance-profile permissions for %s\n' "$principal_arn" >&2
    printf '[validate-aws] Required instance-profile actions: %s\n' "${profile_actions[*]}" >&2
    return 1
  fi

  if ! pass_role_denied="$(aws iam simulate-principal-policy \
    --policy-source-arn "$principal_arn" \
    --action-names iam:PassRole \
    --resource-arns "$role_arn" \
    --context-entries \
      ContextKeyName=iam:PassedToService,ContextKeyValues=ec2.amazonaws.com,ContextKeyType=string \
    --query "EvaluationResults[?EvalDecision!='allowed'].[EvalActionName,EvalDecision]" \
    --output text 2>/dev/null)"; then
    printf '[validate-aws] ERROR: unable to verify iam:PassRole for %s\n' "$principal_arn" >&2
    return 1
  fi

  denied="${role_denied}${role_denied:+$'\n'}${profile_denied}"
  denied="${denied}${denied:+$'\n'}${pass_role_denied}"
  if [[ -n "$denied" ]]; then
    printf '[validate-aws] ERROR: AWS principal lacks required Terraform IAM permissions:\n%s\n' "$denied" >&2
    printf '[validate-aws] Role target: %s\n' "$role_name" >&2
    return 1
  fi

  printf '[validate-aws] OK ipaserver start/stop IAM permissions (%s)\n' "$principal_arn"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  validate_aws_resources
fi
