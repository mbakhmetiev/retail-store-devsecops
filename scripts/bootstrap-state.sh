#!/usr/bin/env bash

set -euo pipefail

AWS_REGION="${AWS_REGION:-us-east-1}"
AWS_ACCOUNT_ID=$(aws sts get-caller-identity \
  --query Account \
  --output text)

BUCKET_NAME="retail-store-tfstate-${AWS_ACCOUNT_ID}"

echo "AWS account: ${AWS_ACCOUNT_ID}"
echo "AWS region:  ${AWS_REGION}"
echo "S3 bucket:   ${BUCKET_NAME}"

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
