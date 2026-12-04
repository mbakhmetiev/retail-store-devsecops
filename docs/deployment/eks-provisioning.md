# Amazon EKS Provisioning

## Architecture

The disposable environment uses standard Amazon EKS with managed EC2 node groups. GitHub Actions orchestrates provisioning and destruction using eksctl and AWS CloudFormation. Argo CD manages application deployment from Git using images published to private Amazon ECR.

Terraform remains responsible for the persistent bootstrap infrastructure. The existing ACM wildcard certificate and Route 53 hosted zone are reused and must survive environment destruction. No additional Terraform state is required for EKS.

Local execution is limited to configuration development, validation and troubleshooting. Cluster creation and destruction are performed through GitHub Actions.

## Prerequisites

- AWS CLI and authorized AWS credentials for read-only local checks.
- mise-managed eksctl (0.232.0) and kubectl (1.36; tested with 1.36.7).
- GNU envsubst, provided by `gettext-base` on Debian.
- A local `.env` populated using `.env.example`.

```bash
mise install
mise exec -- eksctl version
mise exec -- kubectl version --client
command -v envsubst
```

If envsubst is missing on Debian:

```bash
sudo apt install gettext-base
```

## Cluster configuration

The version-controlled template is `deploy/eks/cluster.yaml.tpl`. Environment-specific values are externalized in `.env` and `.env.example`. The local `.env` is not committed. GitHub Actions will supply equivalent environment variables during deployment.

| Parameter                         | Initial configuration  |
| --------------------------------- | ---------------------- |
| Cluster                           | retail-store-devsecops |
| Region                            | us-east-1              |
| Kubernetes                        | 1.36                   |
| EKS mode                          | Standard               |
| VPC CIDR                          | 10.0.0.0/16            |
| Availability zones                | us-east-1a, us-east-1b |
| NAT gateway                       | Single                 |
| Managed node group                | workers                |
| Instance type                     | t3.medium (AMD64)      |
| Desired / minimum / maximum nodes | 3 / 1 / 4              |
| Node operating system             | Amazon Linux 2023      |
| Node storage                      | 30 GiB encrypted gp3   |

A single NAT gateway reduces lab costs but introduces an availability trade-off. Node group capacity limits do not themselves enable workload-driven autoscaling.

## Security decisions

### EKS access entries

```yaml
accessConfig:
  authenticationMode: API
```

Use EKS access entries rather than the legacy aws-auth ConfigMap. This provides an API-based mechanism for managing IAM principal access to Kubernetes. The deployment identity and its Kubernetes authorization must be explicitly reviewed during provisioning.

### EC2 instance metadata protection

```yaml
managedNodeGroups:
  - name: workers
    disableIMDSv1: true
    disablePodIMDS: true
```

Restrict ordinary pods from accessing EC2 instance metadata. Application workloads should not inherit the AWS permissions of the worker node IAM role. Workloads requiring AWS access should use dedicated identities, such as IAM roles for service accounts (IRSA).

IMDSv2 is enforced and pod metadata access is restricted. These settings are defense in depth, not a complete isolation boundary for privileged or host-networked workloads. Validate actual enforcement after provisioning.

### Additional controls

Worker nodes use private subnets, encrypted EBS volumes and disabled SSH access. The EKS IAM OIDC provider is enabled for IRSA; it is distinct from the persistent GitHub Actions OIDC provider. Optional node-role add-on policies are not enabled in the current configuration.

Both public and private EKS API endpoints are currently enabled. Public endpoint CIDR restrictions and secure GitHub-hosted runner connectivity remain unresolved and must be addressed before provisioning.

## Render and validate locally

Check the available standard-support Kubernetes versions:

```bash
source .env
aws eks describe-cluster-versions \
  --region "$AWS_REGION" \
  --query 'clusterVersions[?versionStatus==`STANDARD_SUPPORT`].{Version:clusterVersion,Default:defaultVersion,EndOfSupport:endOfStandardSupportDate}' \
  --output table
```

Render the template for inspection:

```bash
source .env
envsubst < deploy/eks/cluster.yaml.tpl
```

Check that every referenced variable is set and nonempty before rendering (Bash):

```bash
(
  set -euo pipefail
  source .env
  for var in $(envsubst --variables "$(cat deploy/eks/cluster.yaml.tpl)" | sort -u); do
    if [[ -z "${!var:-}" ]]; then
      printf 'Missing required variable: %s\n' "$var" >&2
      exit 1
    fi
  done
  envsubst < deploy/eks/cluster.yaml.tpl |
    eksctl create cluster -f - --dry-run
)
```

The variable check is important because envsubst silently replaces unset variables with empty strings. The rendered configuration does not need to be committed.

Inspect the effective dry-run output for:

- `accessConfig.authenticationMode: API`
- `autoModeConfig.enabled: false`
- `iam.withOIDC: true`
- `managedNodeGroups[].disableIMDSv1: true`
- `managedNodeGroups[].disablePodIMDS: true`
- `managedNodeGroups[].privateNetworking: true`
- `managedNodeGroups[].volumeEncrypted: true`
- `managedNodeGroups[].ssh.allow: false`
- Expected cluster name, region, Kubernetes version, availability zones and node capacity.

The template rendering and eksctl dry-run have succeeded with the intended configuration. Dry-run validates configuration parsing and defaults; it does not prove AWS provisioning permissions, capacity availability, runtime security enforcement or successful teardown.

## Deployment and destruction

Pending implementation: infrastructure IAM permissions, restricted EKS API connectivity, provisioning and destruction workflows, Argo CD bootstrap, AWS Load Balancer Controller, application deployment and HTTPS validation. The dedicated infrastructure IAM role and its OIDC federation have been validated. No EKS cluster has been provisioned.

## GitHub Actions Configuration

GitHub Actions configuration is centralized in `scripts/configure-github.sh`.

The script combines deployment parameters defined in `.env` with persistent AWS resource identifiers retrieved from Terraform outputs.

It is responsible for:

- Synchronizing AWS, ECR, EKS, DNS and ACM repository variables.
- Creating and configuring the infrastructure deployment environment.
- Restricting infrastructure deployments to the `main` branch.
- Verifying that no additional deployment branch or tag policies are authorized.

### Configuration and validation

Load the environment configuration and validate the script:

```bash
source .env
bash -n scripts/configure-github.sh
./scripts/configure-github.sh
```

Inspect the configured repository variables:

```bash
gh variable list --repo "$GITHUB_REPOSITORY"
```

Verify the deployment environment:

```bash
gh api \
  "repos/${GITHUB_REPOSITORY}/environments/${INFRA_DEPLOYMENT_ENVIRONMENT}" \
  --jq '{name, protection_rules, deployment_branch_policy}'
```

Verify the authorized deployment branches:

```bash
gh api \
  "repos/${GITHUB_REPOSITORY}/environments/${INFRA_DEPLOYMENT_ENVIRONMENT}/deployment-branch-policies" \
  --jq '.branch_policies[] | {name, type}'
```

The only authorized deployment policy must be the `main` branch.

### Security considerations

Infrastructure deployment workflows use a dedicated GitHub environment named `infrastructure`.

Unlike the ECR publishing role, the infrastructure deployment role uses an environment-specific OIDC trust condition. Both roles share the persistent GitHub OIDC provider and are managed by `terraform/bootstrap/identity`. See [AWS bootstrap](bootstrap.md) for the trust policy and Terraform procedure.

Because an environment-specific OIDC subject does not identify the originating branch, the GitHub environment deployment branch policy provides an essential additional security control.

The configuration script verifies that only the `main` branch is authorized. Unexpected branch or tag policies cause the script to terminate with an error rather than automatically deleting existing policies.

Required reviewer approval is not currently configured.

### Infrastructure federation validation

The `AWS_INFRA_ROLE_ARN` repository variable is retrieved from the Terraform output `github_infra_deploy_role_arn`. It is not a static credential.

The existing `validate-aws-oidc.yml` workflow uses a matrix to validate both IAM roles independently. The infrastructure job runs in the configured deployment environment; ECR authentication is performed only by the ECR job.

```bash
gh workflow run validate-aws-oidc.yml --repo "$GITHUB_REPOSITORY" --ref main
gh run list --repo "$GITHUB_REPOSITORY" --workflow validate-aws-oidc.yml --limit 3
```

[Run 47359163200](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47359163200) confirmed successful STS federation for both roles and ECR authentication on 2026-12-04. The infrastructure role has no attached permissions policies yet. Negative authorization tests have not been performed.

### Repeatability

The configuration script can be executed repeatedly. Existing repository variables are updated, and the deployment branch policy is not duplicated.

Repeatability has been successfully validated through consecutive executions.

GitHub configuration variables must not use the reserved `GITHUB_` prefix. The deployment environment name is therefore exposed through `INFRA_DEPLOYMENT_ENVIRONMENT`.
