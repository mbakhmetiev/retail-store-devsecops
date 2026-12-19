#!/usr/bin/env bash

set -euo pipefail

if [[ $# -gt 1 || ( $# == 1 && $1 != --destroy ) ]]; then
  echo "Usage: $0 [--destroy]" >&2
  exit 2
fi

if [[ ${1:-} == --destroy ]]; then
  # shellcheck source=/dev/null
  source "$(dirname "${BASH_SOURCE[0]}")/../.env"
fi

AWS_REGION="${AWS_REGION:-us-east-1}"
AWS_ACCOUNT_ID=$(aws sts get-caller-identity \
  --query Account \
  --output text)

BUCKET_NAME="retail-store-tfstate-${AWS_ACCOUNT_ID}"

echo "AWS account: ${AWS_ACCOUNT_ID}"
echo "AWS region:  ${AWS_REGION}"
echo "S3 bucket:   ${BUCKET_NAME}"

create_backend() {
  # Create the state bucket if it does not exist
  if aws s3api head-bucket \
    --bucket "$BUCKET_NAME" \
    --expected-bucket-owner "$AWS_ACCOUNT_ID" 2>/dev/null; then

    echo "State bucket already exists"

  else

    echo "Creating state bucket"

    aws s3api create-bucket \
      --bucket "$BUCKET_NAME" \
      --region "$AWS_REGION"

  fi

  # Enable versioning
  aws s3api put-bucket-versioning \
    --bucket "$BUCKET_NAME" \
    --expected-bucket-owner "$AWS_ACCOUNT_ID" \
    --versioning-configuration Status=Enabled

  # Enable server-side encryption
  aws s3api put-bucket-encryption \
    --bucket "$BUCKET_NAME" \
    --expected-bucket-owner "$AWS_ACCOUNT_ID" \
    --server-side-encryption-configuration \
    '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'

  # Block public access
  aws s3api put-public-access-block \
    --bucket "$BUCKET_NAME" \
    --expected-bucket-owner "$AWS_ACCOUNT_ID" \
    --public-access-block-configuration \
    'BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true'

  echo "Terraform state bucket is ready"
}

destroy_backend() (
  set -euo pipefail
  umask 077
  local identity=${TF_STATE_KEY_IDENTITY:?} registry=${TF_STATE_KEY_REGISTRY:?}
  if [[ ${TF_STATE_BUCKET:?} != "$BUCKET_NAME" || "$identity" == "$registry" ]]; then
    echo "Check the account, backend bucket and state keys in .env" >&2
    exit 1
  fi

  local bucket=(--bucket "$BUCKET_NAME" --expected-bucket-owner "$AWS_ACCOUNT_ID")
  local work
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' EXIT

  if ! aws s3api list-object-versions "${bucket[@]}" --output json \
    >"$work/inventory" 2>"$work/error"; then
    if grep -q '(NoSuchBucket)' "$work/error"; then
      echo "Backend bucket already removed"
      exit 0
    fi
    cat "$work/error" >&2
    exit 1
  fi

  # Only the two configured states and historical lock files belong here.
  jq -e --arg identity "$identity" --arg registry "$registry" '
    [(.Versions // [])[], (.DeleteMarkers // [])[]] |
    if all(.[]; .Key == $identity or .Key == $registry or
      .Key == ($identity + ".tflock") or .Key == ($registry + ".tflock"))
    then . else error("Unexpected objects in backend bucket") end
  ' "$work/inventory" >"$work/objects"

  local key version
  for key in "$identity" "$registry"; do
    if jq -e --arg lock "$key.tflock" \
      'any(.Versions[]?; .Key == $lock and .IsLatest)' "$work/inventory" >/dev/null; then
      echo "Active Terraform lock for $key" >&2
      exit 1
    fi
    version=$(jq -r --arg key "$key" \
      '.Versions[]? | select(.Key == $key and .IsLatest) | .VersionId' "$work/inventory")
    if [[ -z "$version" ]]; then
      # An absent key is valid after a partial cleanup. A masked state needs review.
      if jq -e --arg key "$key" 'any(.[]; .Key == $key)' "$work/objects" >/dev/null; then
        echo "Cannot verify the latest state for $key" >&2
        exit 1
      fi
      continue
    fi
    aws s3api get-object "${bucket[@]}" --key "$key" --version-id "$version" \
      "$work/state" >/dev/null
    if ! jq -es 'length == 1 and (.[0] | .version == 4 and
      (.resources | type == "array") and all(.resources[]; .mode == "data"))' \
      "$work/state" >/dev/null; then
      echo "State is invalid or still contains managed resources: $key" >&2
      exit 1
    fi
  done

  jq 'group_by(.Key)[] | {key: .[0].Key, versions_and_markers: length}' "$work/objects"
  read -r -p "Permanently erase all state history? Type $BUCKET_NAME to confirm: " answer
  [[ "$answer" == "$BUCKET_NAME" ]] || exit 1

  aws s3api list-object-versions "${bucket[@]}" --output json |
    jq -e --slurpfile original "$work/objects" '
      [(.Versions // [])[], (.DeleteMarkers // [])[]] == $original[0]
    ' >/dev/null || {
    echo "Backend inventory changed or could not be read. Retry after all writes stop." >&2
    exit 1
  }

  # Keep the verified current versions until historical batches have succeeded.
  local latest count offset
  for latest in false true; do
    jq --argjson latest "$latest" 'map(select(.IsLatest == $latest) |
      {Key, VersionId})' "$work/objects" >"$work/versions"
    count=$(jq length "$work/versions")
    for ((offset = 0; offset < count; offset += 1000)); do
      jq --argjson start "$offset" '{Objects: .[$start:$start+1000], Quiet: true}' \
        "$work/versions" >"$work/batch"
      aws s3api delete-objects "${bucket[@]}" --delete "file://$work/batch" \
        --output json | jq -se 'all(.[]; (.Errors // []) == [])' >/dev/null || {
        echo "Failed to remove a batch of backend versions" >&2
        exit 1
      }
    done
  done

  aws s3api delete-bucket "${bucket[@]}" --region "$AWS_REGION"
  echo "Removed $BUCKET_NAME"
)

if [[ ${1:-} == --destroy ]]; then
  destroy_backend
else
  create_backend
fi
