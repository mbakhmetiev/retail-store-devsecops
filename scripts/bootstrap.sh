#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: ./scripts/bootstrap.sh --cloud aws [--check]"
}

if [[ $# -lt 2 || $# -gt 3 || $1 != --cloud || $2 != aws || ( $# == 3 && $3 != --check ) ]]; then
  usage >&2
  exit 2
fi

cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=/dev/null
source ./.env

branch=$(git branch --show-current)
case "$branch" in
  main|feature/multi-cloud) ;;
  *) echo "Unsupported deployment branch: $branch" >&2; exit 1 ;;
esac

: "${GITHUB_REPOSITORY:?Set GITHUB_REPOSITORY in .env}"
: "${TF_STATE_KEY_IDENTITY:?Missing identity state key}"
: "${TF_STATE_KEY_REGISTRY:?Missing registry state key}"
: "${INFRA_DEPLOYMENT_ENVIRONMENT:?Missing infrastructure environment}"
for tool in terraform gh aws jq git; do
  command -v "$tool" >/dev/null || { echo "Missing command: $tool" >&2; exit 1; }
done
terraform version >/dev/null
account=$(aws sts get-caller-identity --query Account --output text)
if [[ "$AWS_REGION" != us-east-1 || "$TF_VAR_aws_region" != "$AWS_REGION" ||
  "$TF_STATE_BUCKET" != "retail-store-tfstate-$account" ||
  "$TF_STATE_KEY_IDENTITY" == "$TF_STATE_KEY_REGISTRY" ]]; then
  echo "Check the AWS region, state bucket and distinct state keys in .env" >&2
  exit 1
fi

local_sha=$(git rev-parse HEAD)
published=$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/$branch" --jq .object.sha)
if [[ "$local_sha" != "$published" ]]; then
  echo "Local HEAD must match $GITHUB_REPOSITORY on $branch" >&2
  exit 1
fi

variables=$(gh api --paginate "repos/$GITHUB_REPOSITORY/actions/variables?per_page=100" |
  jq -s 'map(.variables[]) | map({key: .name, value: .value}) | from_entries')
active=$(jq -r '.CLOUD // empty' <<<"$variables")
if [[ -n "$active" ]] && ! jq -e --arg account "$account" --arg branch "$branch" '
  .CLOUD == "aws" and .AWS_ACCOUNT_ID == $account and .DEPLOYMENT_BRANCH == $branch
' <<<"$variables" >/dev/null; then
  echo "Another cloud, account or branch is active. Check the existing foundation." >&2
  exit 1
fi

# Keep the configured immutable repository identity and scope both trust subjects.
subject=${TF_VAR_github_oidc_subject%:ref:refs/heads/*}
immutable_subject=$(gh api "repos/$GITHUB_REPOSITORY" \
  --jq '"repo:\(.owner.login)@\(.owner.id)/\(.name)@\(.id)"')
if [[ ( "$subject" != "$immutable_subject" && "$subject" != "repo:$GITHUB_REPOSITORY" ) ||
  "$subject" == "$TF_VAR_github_oidc_subject" ||
  "$TF_VAR_github_infra_oidc_subject" != "$subject:environment:$INFRA_DEPLOYMENT_ENVIRONMENT" ]]; then
  echo "Check both GitHub OIDC subjects in .env" >&2
  exit 1
fi
if [[ "$branch" == feature/multi-cloud ]]; then
  INFRA_DEPLOYMENT_ENVIRONMENT="$INFRA_DEPLOYMENT_ENVIRONMENT-multi-cloud"
fi
export INFRA_DEPLOYMENT_ENVIRONMENT
export TF_VAR_github_oidc_subject="$subject:ref:refs/heads/$branch"
export TF_VAR_github_infra_oidc_subject="$subject:environment:$INFRA_DEPLOYMENT_ENVIRONMENT"
echo "AWS $account ($AWS_REGION) | $GITHUB_REPOSITORY | $branch | $INFRA_DEPLOYMENT_ENVIRONMENT"
if [[ $# == 3 ]]; then
  echo "Preflight passed"
  exit 0
fi

bash scripts/bootstrap-state.sh
bootstrap_root() {
  local directory="terraform/aws/bootstrap/$1"
  terraform -chdir="$directory" init -reconfigure \
    -backend-config="bucket=$TF_STATE_BUCKET" \
    -backend-config="region=$AWS_REGION" \
    -backend-config="key=$2"
  terraform -chdir="$directory" validate
  terraform -chdir="$directory" apply
}

bootstrap_root identity "$TF_STATE_KEY_IDENTITY"
bootstrap_root registry "$TF_STATE_KEY_REGISTRY"
bash scripts/configure-github.sh "$branch"
gh variable set CLOUD --repo "$GITHUB_REPOSITORY" --body aws
echo "AWS bootstrap complete. Validate federation with:"
echo "gh workflow run validate-aws-oidc.yml --repo $GITHUB_REPOSITORY --ref $branch"
