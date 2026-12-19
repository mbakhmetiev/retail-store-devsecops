# AWS bootstrap

This runbook establishes the persistent AWS foundation for the Retail Store DevSecOps project. Run it before configuring image publishing or deploying the disposable application infrastructure.

## 1. Architecture and lifecycle

The bootstrap separates identity and registry resources into independent Terraform root modules and state files. The S3 backend is created outside these modules so that it exists before Terraform initialization.

```mermaid
flowchart TD
    GH[GitHub Actions - main] -->|Branch or environment OIDC token| STS[AWS STS]
    STS -->|Temporary credentials| ROLE[IAM ECR publishing role]
    STS -->|Temporary credentials| INFRA[IAM infrastructure role]
    OIDC[GitHub OIDC provider] --> STS
    ROLE -->|Scoped publishing permissions| ECR[Six private ECR repositories]
    I[Terraform bootstrap/identity] --> OIDC
    I --> ROLE
    I --> INFRA
    R[Terraform bootstrap/registry] --> ECR
    I -->|Identity state| S3[S3 state backend]
    R -->|Registry state| S3
```

| Component                               | Lifecycle                           | Management                         |
| --------------------------------------- | ----------------------------------- | ---------------------------------- |
| S3 state bucket                         | Persistent                          | `scripts/bootstrap-state.sh`       |
| GitHub OIDC provider and both IAM roles | Persistent                          | `terraform/aws/bootstrap/identity` |
| Private ECR repositories                | Persistent, independently removable | `terraform/aws/bootstrap/registry` |
| GitHub Actions repository variables     | Persistent configuration            | `scripts/configure-github.sh`      |
| VPC, EKS, application and load balancer | Disposable                          | eksctl / GitHub Actions            |

Keeping identity and registry state separate allows registry maintenance without recreating the federation configuration. Both modules use the same repository naming inputs; identity constructs repository ARNs without reading registry remote state. Keep those inputs consistent.

The bootstrap foundation is persistent between normal deployment
cycles but fully removable through intentional decommissioning.

## 2. Prerequisites

- An existing public Route 53 hosted zone.
- An issued ACM certificate covering the application hostname in
  the EKS region.

The hosted zone and certificate are external prerequisites and
must survive full project decommissioning.

- An AWS account and an authenticated AWS CLI session with permissions to manage the bootstrap S3, IAM and ECR resources.
- Terraform >= 1.10 (native S3 locking); the AWS provider constraint is `~> 5.0`. The implementation was validated with AWS provider 5.100.0.
- Git, Bash, GitHub CLI (`gh`), `jq`, and repository write access. GitHub Actions must be enabled.
- Repository development tooling, including TFLint for local hooks. Use the repository tool configuration where supported; verify tool installation before committing.

From the repository root:

```bash
aws sts get-caller-identity
terraform version
gh auth status
```

The local AWS identity provisions the foundation. GitHub Actions uses separate restricted identities for ECR publishing and disposable infrastructure management. Infrastructure federation is validated and provisioning permissions are managed by Terraform.

## 3. Environment configuration

Copy the committed template and edit the local configuration:

```bash
cp .env.example .env
vi .env
```

Representative configuration (replace placeholders with your own values):

```bash
export AWS_REGION="us-east-1"
export GITHUB_REPOSITORY="OWNER/REPOSITORY"
export TF_VAR_aws_region="${AWS_REGION}"
export TF_VAR_github_repository="${GITHUB_REPOSITORY}"
export TF_STATE_BUCKET="retail-store-tfstate-ACCOUNT_ID"
export TF_STATE_KEY_IDENTITY="retail-store/bootstrap/identity/terraform.tfstate"
export TF_STATE_KEY_REGISTRY="retail-store/bootstrap/registry/terraform.tfstate"
export TF_VAR_ecr_repository_prefix="retail-store-sample"
export TF_VAR_ecr_repository_names='["cart","catalog","checkout","orders","ui","load-generator"]'
export TF_VAR_github_oidc_subject="repo:OWNER@OWNER_ID/REPOSITORY@REPOSITORY_ID:ref:refs/heads/main"
export INFRA_DEPLOYMENT_ENVIRONMENT="infrastructure"
export TF_VAR_github_infra_oidc_subject="repo:OWNER@OWNER_ID/REPOSITORY@REPOSITORY_ID:environment:${INFRA_DEPLOYMENT_ENVIRONMENT}"
```

The exact OIDC subject must match the token issued for the repository (see section 5). The legacy `TF_VAR_github_repository` setting may remain in the template; it is not the authoritative trust subject.

```bash
source .env
```

Keep `.env`, saved plans (`*.tfplan`), local Terraform working directories and state files out of Git. Commit `.env.example` and provider dependency lock files. Do not store AWS access keys or GitHub tokens in the environment template.

### Backend settings versus Terraform input variables

Terraform initializes its backend before evaluating ordinary input variables. A backend block cannot reference `var.aws_region`, `var.state_bucket`, or other ordinary Terraform variables. `TF_VAR_*` supplies root-module inputs, not backend configuration.

Both root modules declare:

```hcl
backend "s3" {
  encrypt      = true
  use_lockfile = true
}
```

Supply the bucket, region and state key through `terraform init -backend-config` as shown below. This keeps environment-specific values outside the Terraform source.

## 4. Create and validate the state backend

```bash
bash scripts/bootstrap-state.sh
```

The script derives the bucket name from the authenticated AWS account and configures versioning, SSE-S3 encryption and public access blocking. Ensure its resulting bucket matches `TF_STATE_BUCKET`. The current implementation was validated in `us-east-1`; review bucket creation region handling before using another region. A failed bucket existence check may also indicate insufficient access rather than a missing bucket.

```bash
aws s3api head-bucket --bucket "$TF_STATE_BUCKET" \
  --expected-bucket-owner "$(aws sts get-caller-identity --query Account --output text)"
aws s3api get-bucket-location --bucket "$TF_STATE_BUCKET"
aws s3api get-bucket-versioning --bucket "$TF_STATE_BUCKET"
aws s3api get-bucket-encryption --bucket "$TF_STATE_BUCKET"
aws s3api get-public-access-block --bucket "$TF_STATE_BUCKET"
```

Expected: versioning enabled, AES256 encryption, all four public access block settings true. A null location constraint denotes `us-east-1`.

Native S3 state locking uses a lock object alongside each state key. The provisioning identity needs access to the state and permission to create, read and delete the lock object. Do not disable locking to bypass contention. Lock acquisition and release were observed during implementation; concurrent contention has not been tested.

## 5. Configure the GitHub OIDC subject

Each AWS role trust policy authorizes an exact GitHub token subject, not a wildcard repository or branch pattern. The ECR role uses the `main` branch subject; the infrastructure role uses the `infrastructure` environment subject.

Inspect the repository identifiers:

```bash
gh api "repos/${GITHUB_REPOSITORY}" \
  --jq '{repository: .full_name, repository_id: .id, owner_id: .owner.id, created_at: .created_at}'
```

For repositories using immutable subject claims, construct the subject:

```bash
gh api "repos/${GITHUB_REPOSITORY}" \
  --jq '"repo:\(.owner.login)@\(.owner.id)/\(.name)@\(.id):ref:refs/heads/main"'
```

Set the result as `TF_VAR_github_oidc_subject` in `.env`, then source the file again. This is the format validated for this project. Repositories using legacy claims may instead emit `repo:OWNER/REPOSITORY:ref:refs/heads/main`. Custom subject templates and environment-based workflows can also change the claim. Repository metadata alone does not establish which format is emitted: confirm against the actual claim or applicable repository OIDC configuration.

For the infrastructure role, set `TF_VAR_github_infra_oidc_subject` using the same immutable repository identifiers and the suffix `:environment:infrastructure`. Both subject formats have been validated through STS. The GitHub environment restricts deployments to `main`; the environment subject itself does not encode the branch.

The shared trust policy template `policies/github-trust.json.tftpl` uses the GitHub OIDC provider as its federated principal, `sts:AssumeRoleWithWebIdentity` as its action, and exact `StringEquals` conditions for:

- `token.actions.githubusercontent.com:aud`: `sts.amazonaws.com`
- `token.actions.githubusercontent.com:sub`: the configured subject

No static AWS credentials are required in GitHub.

## 6. Provision identity and registry

Initialize both independent roots:

```bash
terraform -chdir=terraform/aws/bootstrap/identity init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="region=${AWS_REGION}" \
  -backend-config="key=${TF_STATE_KEY_IDENTITY}"

terraform -chdir=terraform/aws/bootstrap/registry init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="region=${AWS_REGION}" \
  -backend-config="key=${TF_STATE_KEY_REGISTRY}"
```

For an existing checkout, use `-reconfigure` only when intentionally reconnecting to the correct existing backend. Changing a backend key does not migrate state automatically. Never apply against an accidentally empty state.

Validate and review the identity plan:

```bash
terraform -chdir=terraform/aws/bootstrap/identity validate
terraform -chdir=terraform/aws/bootstrap/identity plan -out=identity.tfplan
terraform -chdir=terraform/aws/bootstrap/identity show identity.tfplan
terraform -chdir=terraform/aws/bootstrap/identity apply identity.tfplan
```

Repeat for the registry:

```bash
terraform -chdir=terraform/aws/bootstrap/registry validate
terraform -chdir=terraform/aws/bootstrap/registry plan -out=registry.tfplan
terraform -chdir=terraform/aws/bootstrap/registry show registry.tfplan
terraform -chdir=terraform/aws/bootstrap/registry apply registry.tfplan
```

Review each plan before applying. If the OIDC provider already exists in the account, establish its ownership and import it if appropriate instead of attempting to create a duplicate or taking ownership of a shared provider without agreement.

### Identity resources

The module creates the GitHub OIDC provider, `retail-store-github-ecr-publish` IAM role and its inline `ecr-image-publishing` policy. The module also creates `retail-store-github-infra-deploy`, reusing the provider and trust template with the environment-specific subject. Both roles have a maximum session duration of 3600 seconds; the validation workflow requests 900 seconds.

The permission policy grants `ecr:GetAuthorizationToken` on `*` (this operation does not support repository-level scoping). The following operations are restricted to the six configured repository ARNs:

- `ecr:BatchCheckLayerAvailability`
- `ecr:InitiateLayerUpload`
- `ecr:UploadLayerPart`
- `ecr:CompleteLayerUpload`
- `ecr:PutImage`
- `ecr:BatchGetImage`

This is a dedicated publishing policy, not a general ECR administration or deployment policy. It does not grant repository deletion or full image pull permissions.

The infrastructure role has Terraform-managed permissions for the disposable AWS lifecycle. Its trust relationship was validated independently before provisioning permissions were introduced.

### Registry resources

The registry module creates `retail-store-sample-{component}` repositories for cart, catalog, checkout, orders, ui and load-generator. Each uses immutable image tags, AES256 encryption, scan on push and `force_delete = true`. Scan on push is complementary to CI image scanning; the registry scanning mode and coverage depend on the account configuration.

## 7. Validate AWS resources

```bash
terraform -chdir=terraform/aws/bootstrap/identity state list
terraform -chdir=terraform/aws/bootstrap/registry state list
terraform -chdir=terraform/aws/bootstrap/identity output
terraform -chdir=terraform/aws/bootstrap/registry output

aws iam get-role --role-name retail-store-github-ecr-publish \
  --query 'Role.{Arn:Arn,Trust:AssumeRolePolicyDocument,MaxSessionDuration:MaxSessionDuration}'
aws iam get-role-policy --role-name retail-store-github-ecr-publish \
  --policy-name ecr-image-publishing
aws iam list-attached-role-policies --role-name retail-store-github-ecr-publish
aws iam list-role-policies --role-name retail-store-github-ecr-publish

aws iam get-role --role-name retail-store-github-infra-deploy \
  --query 'Role.{Arn:Arn,Trust:AssumeRolePolicyDocument,MaxSessionDuration:MaxSessionDuration}'
aws iam list-attached-role-policies --role-name retail-store-github-infra-deploy
aws iam list-role-policies --role-name retail-store-github-infra-deploy

aws ecr describe-repositories --region "$AWS_REGION" \
  --query "repositories[?starts_with(repositoryName, '${TF_VAR_ecr_repository_prefix}-')].{Name:repositoryName,Tags:imageTagMutability,Encryption:encryptionConfiguration.encryptionType,ScanOnPush:imageScanningConfiguration.scanOnPush}"
```

Verify the exact trust subject, audience, role permissions, six repository names and registry settings. Run both plans again; the expected result is no changes.

```bash
terraform -chdir=terraform/aws/bootstrap/identity plan
terraform -chdir=terraform/aws/bootstrap/registry plan
```

## 8. Configure GitHub Actions

The centralized `scripts/configure-github.sh` script retrieves the AWS account through STS, both role ARNs from the identity module outputs and the registry hostname from the registry module output. It checks account and region consistency and synchronizes repository variables, including:

| Variable                       | Source                                         |
| ------------------------------ | ---------------------------------------------- |
| `AWS_ACCOUNT_ID`               | `aws sts get-caller-identity`                  |
| `AWS_REGION`                   | Local environment                              |
| `AWS_ECR_ROLE_ARN`             | Identity output `github_ecr_publish_role_arn`  |
| `AWS_INFRA_ROLE_ARN`           | Identity output `github_infra_deploy_role_arn` |
| `AWS_ECR_REGISTRY`             | Registry output `ecr_registry`                 |
| `INFRA_DEPLOYMENT_ENVIRONMENT` | Local environment                              |

```bash
source .env
./scripts/configure-github.sh
gh variable list --repo "$GITHUB_REPOSITORY"
```

The script also synchronizes deployment parameters and configures the main-only infrastructure environment (see [EKS provisioning](eks-provisioning.md)). Consecutive executions succeeded. Updates are not atomic; rerun after correcting any partial failure.

Confirm the values refer to the intended account, region, role and registry. These are configuration identifiers, not credentials. The AWS access key, secret key and session token are obtained dynamically through OIDC.

## 9. Validate federation and ECR authentication

The manual workflow `.github/workflows/validate-aws-oidc.yml` runs only on `main`. A matrix executes the same identity validation for both roles on independent runners, with `fail-fast: false`. The ECR entry uses an empty environment value and runs ECR authentication and registry checks; the infrastructure entry uses `INFRA_DEPLOYMENT_ENVIRONMENT` and skips those checks. Each execution uses job-level `id-token: write`, `aws-actions/configure-aws-credentials@v6.3.1` with `allowed-account-ids`, a 900-second requested role session and `aws-actions/amazon-ecr-login@v2`. It explicitly checks the STS account, assumed role ARN and registry hostname. No image is pushed by this workflow.

```bash
gh workflow run validate-aws-oidc.yml --repo "$GITHUB_REPOSITORY" --ref main
gh run list --repo "$GITHUB_REPOSITORY" --workflow validate-aws-oidc.yml --limit 5
```

Select the newly created run ID from the output:

```bash
RUN_ID=REPLACE_WITH_NEW_RUN_ID
gh run watch "$RUN_ID" --repo "$GITHUB_REPOSITORY" --exit-status
gh run view "$RUN_ID" --repo "$GITHUB_REPOSITORY"
gh run view "$RUN_ID" --repo "$GITHUB_REPOSITORY" --log
```

Expected log messages:

```text
Assuming role with OIDC
Authenticated as assumedRoleId ...
AWS identity successfully validated
ECR authentication successfully validated
Logging out of registry ...
```

Positive OIDC federation has been validated for both IAM roles,
including the expected STS identity and private ECR authentication.
Negative authorization tests remain deferred.

## 10. Troubleshooting

### STS denies AssumeRoleWithWebIdentity

Check the provider ARN, audience, exact subject, branch and deployment environment. Inspect CloudTrail in the appropriate region for the failed STS event:

```bash
aws cloudtrail lookup-events --region "$AWS_REGION" \
  --lookup-attributes AttributeKey=EventName,AttributeValue=AssumeRoleWithWebIdentity \
  --max-results 20 --output json |
  jq '.Events[].CloudTrailEvent | fromjson |
      {eventTime, errorCode, errorMessage, subject: .userIdentity.userName, principalId: .userIdentity.principalId, role: .requestParameters.roleArn}'
```

CloudTrail delivery may be delayed; the available identity fields vary by event. Inspect the relevant event locally if the filtered fields are insufficient. During implementation the legacy subject did not match the actual immutable subject containing owner and repository IDs. Updating the exact trust condition resolved the failure. Do not broaden the policy to a wildcard to bypass this problem.

### Workflow still uses an older action version

Verify the PR is merged and inspect the workflow on `main`, not only the feature branch:

```bash
gh api "repos/${GITHUB_REPOSITORY}/contents/.github/workflows/validate-aws-oidc.yml?ref=main" \
  --jq '.content' | base64 -d | grep configure-aws-credentials
```

Dispatch a new run after merging rather than rerunning an older execution tied to an earlier commit.

### No PR checks or workflow runs

Check GitHub service status before modifying working workflow definitions:

```bash
curl -fsSL https://www.githubstatus.com/api/v2/summary.json |
  jq '.components[] | select(.name == "Actions" or .name == "Webhooks" or .name == "Pull Requests") | {name,status}'
```

During implementation, a GitHub outage delayed PR checks; they eventually executed successfully without workflow changes.

## 11. Maintenance and teardown

### Routine environment destruction

Use the Destroy Environment workflow to remove the disposable
application environment. Retain the bootstrap foundation for
subsequent deployment cycles.

ECR image storage and S3 state storage may incur charges even
when the application is not deployed.

### Complete decommissioning

Full decommissioning permanently removes project-owned AWS
resources, including published images and Terraform state history.

Preserve the external Route 53 hosted zone, ACM certificate and
unrelated AWS resources.

#### 1. Destroy the application environment

Follow the [EKS destruction procedure](eks-provisioning.md).
Independently verify that dependent application infrastructure
has been removed.

Stop application delivery and prevent new deployment or publishing
runs during decommissioning.

From the repository root:

```bash
source .env

gh run list --repo "$GITHUB_REPOSITORY" --status queued
gh run list --repo "$GITHUB_REPOSITORY" --status in_progress

aws sts get-caller-identity
```

Resolve active or queued operations before proceeding.

#### 2. Review resource ownership and destruction plans

```bash
aws iam list-roles \
  --query "Roles[?contains(to_string(AssumeRolePolicyDocument), 'token.actions.githubusercontent.com')].RoleName"

terraform -chdir=terraform/aws/bootstrap/registry state list
terraform -chdir=terraform/aws/bootstrap/identity state list

terraform -chdir=terraform/aws/bootstrap/registry plan -destroy
terraform -chdir=terraform/aws/bootstrap/identity plan -destroy
```

Verify that the GitHub OIDC provider has no external dependencies.
If it is shared, stop and establish a separate ownership and
retention procedure before continuing.

Review the registry contents and retain any images or reports
required for future investigations.

#### 3. Destroy registry and identity resources

```bash
terraform -chdir=terraform/aws/bootstrap/registry destroy
```

The configured `force_delete = true` permits deletion of nonempty
ECR repositories. All stored images and rollback artifacts are
permanently removed.

After registry destruction succeeds:

```bash
terraform -chdir=terraform/aws/bootstrap/identity destroy
```

Review each destruction plan and approve interactively.

#### 4. Verify Terraform-managed resource removal

```bash
terraform -chdir=terraform/aws/bootstrap/registry state list
terraform -chdir=terraform/aws/bootstrap/identity state list

aws ecr describe-repositories --region "$AWS_REGION"

aws iam list-roles \
  --query "Roles[?starts_with(RoleName, 'retail-store-')].RoleName"

aws iam list-policies --scope Local \
  --query "Policies[?starts_with(PolicyName, 'retail-store-')].PolicyName"

aws iam list-open-id-connect-providers
```

Both Terraform states must be empty. Confirm that the specific
project repositories, roles, policies and owned OIDC provider
have been removed. Do not delete unrelated resources.

#### 5. Retire the versioned S3 backend

Perform this step only after all dependent Terraform resources
have been destroyed.

Retain a securely stored state backup if required by your
retention policy. Never publish Terraform state or saved plans.

Verify bucket ownership and inspect all object versions:

```bash
aws s3api head-bucket \
  --bucket "$TF_STATE_BUCKET" \
  --expected-bucket-owner \
    "$(aws sts get-caller-identity --query Account --output text)"

aws s3api list-object-versions \
  --bucket "$TF_STATE_BUCKET" \
  --query '{Versions:Versions[].Key,DeleteMarkers:DeleteMarkers[].Key}'
```

Confirm that the bucket is dedicated to this project and contains
only state and lock objects that can be permanently removed.

The following procedure supports a dedicated lab bucket with
up to 1,000 combined object versions and delete markers.

```bash
(
  set -euo pipefail
  umask 077

  manifest=$(mktemp)
  trap 'rm -f "$manifest"' EXIT

  account=$(aws sts get-caller-identity --query Account --output text)

  aws s3api list-object-versions \
    --bucket "$TF_STATE_BUCKET" \
    --expected-bucket-owner "$account" \
    --output json |
    jq '{
      Objects: (
        ((.Versions // []) + (.DeleteMarkers // []))
        | map({Key, VersionId})
      ),
      Quiet: true
    }' > "$manifest"

  count=$(jq '.Objects | length' "$manifest")

  jq '[.Objects[].Key] | unique' "$manifest"
  printf 'Object versions and delete markers: %s\n' "$count"

  if (( count > 1000 )); then
    echo "More than 1000 entries: use reviewed batched deletion."
    exit 1
  fi

  read -r -p "Permanently remove this state history? Type yes: " confirm
  [[ "$confirm" == yes ]]

  if (( count > 0 )); then
    aws s3api delete-objects \
      --bucket "$TF_STATE_BUCKET" \
      --expected-bucket-owner "$account" \
      --delete "file://${manifest}" \
      --output json |
      jq -se '[.[] | .Errors[]?] | length == 0'
  fi

  aws s3api list-object-versions \
    --bucket "$TF_STATE_BUCKET" \
    --expected-bucket-owner "$account" \
    --output json |
    jq -e '((.Versions // []) | length) == 0 and
           ((.DeleteMarkers // []) | length) == 0'

  aws s3api delete-bucket \
    --bucket "$TF_STATE_BUCKET" \
    --expected-bucket-owner "$account" \
    --region "$AWS_REGION"
)
```

#### 6. Verify final decommissioning

```bash
aws s3api list-buckets \
  --query "Buckets[?Name=='${TF_STATE_BUCKET}'].Name"

aws route53 get-hosted-zone \
  --id "$ROUTE53_HOSTED_ZONE_ID" \
  --query 'HostedZone.Name'

aws acm describe-certificate \
  --region "$AWS_REGION" \
  --certificate-arn "$ACM_CERTIFICATE_ARN" \
  --query 'Certificate.{Domain:DomainName,Status:Status}'
```

The state bucket must be absent. The hosted zone and certificate
must remain available.

GitHub configuration variables may remain after AWS destruction.
They are refreshed by the configuration script during the next
bootstrap. Do not dispatch AWS workflows while the foundation
is absent.

### Reconstruction

To recreate the foundation, repeat the bootstrap procedure,
initialize the remote backend, provision identity and registry
resources, synchronize GitHub configuration and validate federation.

Publish a complete new application release before deploying EKS.
Previous release tags in Git may reference images that no longer
exist in ECR.

## 12. Validation scope and limitations

Bootstrap provisioning, positive OIDC federation, image publishing,
routine environment destruction and complete decommissioning
have been validated.

The consolidated backend deletion example includes additional
ownership and failure checks beyond the original validated procedure.

Reconstruction after complete decommissioning, negative OIDC
authorization tests and concurrent S3 lock contention remain
deferred.

See the [architecture acceptance report](../validation/e2e-acceptance.md)
for detailed validation results and limitations.
