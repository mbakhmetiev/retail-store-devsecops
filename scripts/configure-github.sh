#!/usr/bin/env bash

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# shellcheck source=/dev/null
source "${PROJECT_ROOT}/.env"

GITHUB_VARIABLES=(
  DEPLOYMENT_BRANCH
  AWS_ACCOUNT_ID
  AWS_REGION
  AWS_ECR_ROLE_ARN
  AWS_ECR_REGISTRY
  APP_DOMAIN
  ROUTE53_HOSTED_ZONE_ID
  ACM_CERTIFICATE_ARN
  EKS_CLUSTER_NAME
  EKS_KUBERNETES_VERSION
  EKS_AVAILABILITY_ZONE_1
  EKS_AVAILABILITY_ZONE_2
  EKS_VPC_CIDR
  EKS_NAT_GATEWAY
  EKS_NODEGROUP_NAME
  EKS_NODE_INSTANCE_TYPE
  EKS_NODE_DESIRED_CAPACITY
  EKS_NODE_MIN_SIZE
  EKS_NODE_MAX_SIZE
  EKS_NODE_VOLUME_SIZE
  EKS_NODE_VOLUME_TYPE
  EKS_NODE_AMI_FAMILY
  PROJECT_NAME
  ENVIRONMENT
  INFRA_DEPLOYMENT_ENVIRONMENT
  AWS_INFRA_ROLE_ARN
  AWS_LBC_POLICY_ARN
  APP_NAMESPACE
  ARGOCD_NAMESPACE
  ARGOCD_APP_NAME
  AWS_ECR_REPOSITORY_PREFIX
  APP_SYNC_TIMEOUT
)

destroy_variables() {
  local existing variable answer
  local repo=${GITHUB_REPOSITORY:?}
  existing=$(gh api --paginate "repos/$repo/actions/variables?per_page=100" \
    --jq '.variables[].name')
  local pending=()
  for variable in "${GITHUB_VARIABLES[@]}" CLOUD; do
    if grep -Fxq "$variable" <<<"$existing"; then
      pending+=("$variable")
    fi
  done

  if [[ ${#pending[@]} == 0 ]]; then
    echo "No project variables left in $repo"
    return
  fi

  printf '  %s\n' "${pending[@]}"
  read -r -p "Delete these repository variables? Type $repo to confirm: " answer
  [[ "$answer" == "$repo" ]] || exit 1
  for variable in "${pending[@]}"; do
    gh variable delete "$variable" --repo "$repo"
  done
}

if [[ $# -gt 1 ]]; then
  echo "Usage: $0 [branch|--destroy]" >&2
  exit 2
fi
if [[ ${1:-} == --destroy ]]; then
  destroy_variables
  exit 0
fi

DEPLOYMENT_BRANCH=${1:-main}
case "$DEPLOYMENT_BRANCH" in
  main) ;;
  feature/multi-cloud) INFRA_DEPLOYMENT_ENVIRONMENT="$INFRA_DEPLOYMENT_ENVIRONMENT-multi-cloud" ;;
  *) echo "Unsupported deployment branch" >&2; exit 1 ;;
esac

: "${AWS_REGION:?AWS_REGION is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
: "${APP_NAMESPACE:?APP_NAMESPACE is required}"
: "${ARGOCD_NAMESPACE:?ARGOCD_NAMESPACE is required}"
: "${ARGOCD_APP_NAME:?ARGOCD_APP_NAME is required}"
: "${APP_SYNC_TIMEOUT:?APP_SYNC_TIMEOUT is required}"
: "${TF_VAR_ecr_repository_prefix:?ECR repository prefix is required}"

AWS_ECR_REPOSITORY_PREFIX="$TF_VAR_ecr_repository_prefix"

if [[ ! "$APP_SYNC_TIMEOUT" =~ ^[1-9][0-9]*$ ]]; then
  echo "ERROR: APP_SYNC_TIMEOUT must be a positive integer" >&2
  exit 1
fi

for command in aws terraform gh jq; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "ERROR: Required command not found: ${command}" >&2
    exit 1
  fi
done

echo "=== Retrieving AWS configuration ==="

AWS_ACCOUNT_ID=$(aws sts get-caller-identity \
  --query Account \
  --output text)

AWS_ECR_ROLE_ARN=$(terraform \
  -chdir="${PROJECT_ROOT}/terraform/aws/bootstrap/identity" \
  output -raw github_ecr_publish_role_arn)

AWS_INFRA_ROLE_ARN=$(terraform \
  -chdir="${PROJECT_ROOT}/terraform/aws/bootstrap/identity" \
  output -raw github_infra_deploy_role_arn)

AWS_LBC_POLICY_ARN=$(terraform \
  -chdir="${PROJECT_ROOT}/terraform/aws/bootstrap/identity" \
  output -raw aws_load_balancer_controller_policy_arn)

AWS_ECR_REGISTRY=$(terraform \
  -chdir="${PROJECT_ROOT}/terraform/aws/bootstrap/registry" \
  output -raw ecr_registry)

: "${AWS_ACCOUNT_ID:?Unable to retrieve AWS account ID}"
: "${AWS_ECR_ROLE_ARN:?Unable to retrieve IAM role ARN}"
: "${AWS_ECR_REGISTRY:?Unable to retrieve ECR registry}"
: "${AWS_INFRA_ROLE_ARN:?Unable to retrieve infrastructure IAM role ARN}"
: "${AWS_LBC_POLICY_ARN:?Unable to retrieve Load Balancer Controller IAM policy ARN}"

if [[ "$AWS_ECR_ROLE_ARN" != arn:*:iam::"${AWS_ACCOUNT_ID}":role/* ]]; then
  echo "ERROR: IAM role belongs to an unexpected AWS account" >&2
  exit 1
fi

if [[ "$AWS_ECR_REGISTRY" != "${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}."* ]]; then
  echo "ERROR: ECR registry account or region mismatch" >&2
  exit 1
fi

if [[ "$AWS_INFRA_ROLE_ARN" != arn:*:iam::"${AWS_ACCOUNT_ID}":role/* ]]; then
  echo "ERROR: Infrastructure IAM role belongs to an unexpected AWS account" >&2
  exit 1
fi

if [[ "$AWS_LBC_POLICY_ARN" != arn:*:iam::"${AWS_ACCOUNT_ID}":policy/* ]]; then
  echo "ERROR: Load Balancer Controller IAM policy belongs to an unexpected AWS account" >&2
  exit 1
fi

echo "=== Configuration ==="
echo "GitHub repository: ${GITHUB_REPOSITORY}"
echo "AWS account:       ${AWS_ACCOUNT_ID}"
echo "AWS region:        ${AWS_REGION}"
echo "IAM role ARN:      ${AWS_ECR_ROLE_ARN}"
echo "ECR registry:      ${AWS_ECR_REGISTRY}"
echo "Infra role ARN:    ${AWS_INFRA_ROLE_ARN}"
echo "LBC policy ARN:    ${AWS_LBC_POLICY_ARN}"
echo "ECR repo prefix:   ${AWS_ECR_REPOSITORY_PREFIX}"

echo "=== Configuring GitHub Actions variables ==="

for variable in "${GITHUB_VARIABLES[@]}"; do
  if [[ -z "${!variable:-}" ]]; then
    echo "ERROR: ${variable} is required" >&2
    exit 1
  fi

  echo "Configuring ${variable}"

  gh variable set "$variable" \
    --repo "$GITHUB_REPOSITORY" \
    --body "${!variable}"
done

echo "=== GitHub Actions variables configured successfully ==="

echo "=== Configuring GitHub deployment environment ==="

ENVIRONMENT_API="repos/${GITHUB_REPOSITORY}/environments/${INFRA_DEPLOYMENT_ENVIRONMENT}"

gh api \
  --method PUT \
  "$ENVIRONMENT_API" \
  --input - >/dev/null <<'JSON'
{
  "deployment_branch_policy": {
    "protected_branches": false,
    "custom_branch_policies": true
  }
}
JSON

echo "=== Configuring deployment branch policy ==="

BRANCH_POLICY_COUNT=$(gh api \
  "${ENVIRONMENT_API}/deployment-branch-policies" \
  --paginate | jq -s --arg branch "$DEPLOYMENT_BRANCH" '[.[].branch_policies[] |
    select(.name == $branch and .type == "branch")] |
    length')

if [[ "$BRANCH_POLICY_COUNT" == "0" ]]; then
  gh api \
    --method POST \
    "${ENVIRONMENT_API}/deployment-branch-policies" \
    -f name="$DEPLOYMENT_BRANCH" \
    -f type=branch >/dev/null
else
  echo "Deployment branch policy for $DEPLOYMENT_BRANCH already exists"
fi

echo "=== Verifying deployment branch policies ==="

BRANCH_POLICIES=$(gh api \
  "${ENVIRONMENT_API}/deployment-branch-policies" \
  --paginate \
  --jq '.branch_policies[] | {name, type}')

if ! jq -es --arg branch "$DEPLOYMENT_BRANCH" '
  length == 1 and
  .[0].name == $branch and
  .[0].type == "branch"
' <<<"$BRANCH_POLICIES" >/dev/null; then
  echo "ERROR: Only $DEPLOYMENT_BRANCH must be authorized" >&2
  exit 1
fi

echo "$BRANCH_POLICIES"

echo "=== GitHub configuration completed successfully ==="
