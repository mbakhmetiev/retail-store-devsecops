#!/usr/bin/env bash

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

source "${PROJECT_ROOT}/.env"

: "${AWS_REGION:?AWS_REGION is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"

for command in aws terraform gh; do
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
  -chdir="${PROJECT_ROOT}/terraform/bootstrap/identity" \
  output -raw github_ecr_publish_role_arn)

AWS_ECR_REGISTRY=$(terraform \
  -chdir="${PROJECT_ROOT}/terraform/bootstrap/registry" \
  output -raw ecr_registry)

: "${AWS_ACCOUNT_ID:?Unable to retrieve AWS account ID}"
: "${AWS_ECR_ROLE_ARN:?Unable to retrieve IAM role ARN}"
: "${AWS_ECR_REGISTRY:?Unable to retrieve ECR registry}"

if [[ "$AWS_ECR_ROLE_ARN" != arn:*:iam::"${AWS_ACCOUNT_ID}":role/* ]]; then
  echo "ERROR: IAM role belongs to an unexpected AWS account" >&2
  exit 1
fi

if [[ "$AWS_ECR_REGISTRY" != "${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}."* ]]; then
  echo "ERROR: ECR registry account or region mismatch" >&2
  exit 1
fi

echo "=== Configuration ==="
echo "GitHub repository: ${GITHUB_REPOSITORY}"
echo "AWS account:       ${AWS_ACCOUNT_ID}"
echo "AWS region:        ${AWS_REGION}"
echo "IAM role ARN:      ${AWS_ECR_ROLE_ARN}"
echo "ECR registry:      ${AWS_ECR_REGISTRY}"

echo "=== Configuring GitHub Actions variables ==="

for variable in \
  AWS_ACCOUNT_ID \
  AWS_REGION \
  AWS_ECR_ROLE_ARN \
  AWS_ECR_REGISTRY
do
  echo "Configuring ${variable}"

  gh variable set "$variable" \
    --repo "$GITHUB_REPOSITORY" \
    --body "${!variable}"
done

echo "=== GitHub Actions variables configured successfully ==="
