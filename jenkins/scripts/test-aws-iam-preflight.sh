#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

cat >"$tmp_dir/aws" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "$1 $2" in
  "sts get-caller-identity")
    printf '%s\n' 'arn:aws:iam::037356316600:user/tester'
    ;;
  "iam simulate-principal-policy")
    if [[ "${AWS_SIMULATE_DENY:-false}" == "true" ]]; then
      printf '%s\n' $'iam:CreateRole\timplicitDeny'
    fi
    ;;
  *)
    exit 0
    ;;
esac
EOF
chmod +x "$tmp_dir/aws"

export PATH="$tmp_dir:$PATH"
export REQUIRE_TERRAFORM=true
export CREATE_KEYPAIR=true
export CREATE_NEW_SG=true
export IPASERVER_EC2_STARTSTOP_IAM_ENABLED=true
export ENVIRONMENT=test

source "$REPO_ROOT/jenkins/scripts/validate-aws-resources.sh"

AWS_SIMULATE_DENY=false validate_aws_resources >/dev/null
if AWS_SIMULATE_DENY=true validate_aws_resources >"$tmp_dir/out" 2>&1; then
  echo "ERROR: IAM preflight accepted denied iam:CreateRole" >&2
  exit 1
fi
grep -q 'iam:CreateRole' "$tmp_dir/out"
grep -q 'iam:PassedToService' "$REPO_ROOT/jenkins/scripts/validate-aws-resources.sh"
jq -e '
  .Statement
  | any(
      ((.Action | type) == "array")
      and (.Action | index("iam:SimulatePrincipalPolicy"))
    )
' "$REPO_ROOT/jenkins/iam/e2etestkona-deployment-policy.json" >/dev/null
! grep -q '"iam:\*"' "$REPO_ROOT/jenkins/iam/e2etestkona-deployment-policy.json"
test "$(jq -c . "$REPO_ROOT/jenkins/iam/e2etestkona-deployment-policy.json" | awk '{print length($0)}')" -le 2048

echo "OK: Terraform IAM permissions are rejected before apply when denied"
