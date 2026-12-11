![Banner](./docs/images/Cyber-Office-AWS-to-Cloud-Security.png)

# AWS Security Lab

A disposable cloud-native environment for practical DevSecOps,
cloud security, workload protection and runtime security experimentation.

Based on the [AWS Retail Store Sample App](https://github.com/aws-containers/retail-store-sample-app),
the upstream repository has been streamlined to retain the application
engineering and deployment capabilities relevant to AWS, while preserving
a foundation for future development.

## Architecture

```mermaid
flowchart TD
    DEV[Source Code] --> PR[Pull Request Validation]
    PR --> MAIN[Merge to main]
    MAIN --> BUILD[Build, Scan and SBOM]
    BUILD --> ECR[Private Amazon ECR]
    BUILD --> RELEASE[Release Promotion]
    RELEASE --> ARGO[Argo CD]
    ARGO --> EKS[Amazon EKS]
    ECR --> EKS
    TF[Terraform] --> FOUNDATION[Persistent AWS Foundation]
    FOUNDATION --> ECR
    GH[GitHub Actions] --> EKS
    USER[Application Users] --> ALB[Application Load Balancer]
    ALB --> EKS
```

The infrastructure is divided into two independent lifecycles:

| Persistent foundation      | Disposable environment                   |
| -------------------------- | ---------------------------------------- |
| S3 Terraform state         | VPC and networking                       |
| GitHub OIDC provider       | Amazon EKS                               |
| AWS IAM roles and policies | EC2 worker nodes                         |
| Private ECR repositories   | Argo CD                                  |
| Route 53 hosted zone       | AWS Load Balancer Controller             |
| ACM certificate            | Application workloads and databases      |
|                            | Application Load Balancer and DNS record |

![Retail Store Application](./docs/images/screenshot.png)

## Prerequisites

- AWS account with permissions to provision the persistent foundation.
- GitHub repository with Actions enabled and administrative access.
- Existing public Route 53 hosted zone and ACM certificate covering
  the application hostname in the EKS region.
- AWS region `us-east-1` (currently supported bootstrap configuration).
- Git, Bash, GitHub CLI and mise.

```bash
git clone https://github.com/mbakhmetiev/retail-store-devsecops.git
cd retail-store-devsecops

mise install awscli terraform jq

aws sts get-caller-identity
gh auth status
```

For application development and testing, see the
[Developer guide](DEVELOPER_GUIDE.md).

## Initial setup

Complete this section once for each AWS and GitHub environment.

### Configure the environment

```bash
cp .env.example .env
vi .env
source .env
```

Configure the AWS region, repository, Terraform backend, OIDC subjects,
EKS configuration, ECR repositories, DNS hosted zone and ACM certificate.

See the [AWS bootstrap runbook](docs/deployment/bootstrap.md) for
configuration requirements and GitHub OIDC subject formats.

Set `TF_STATE_BUCKET` to `retail-store-tfstate-ACCOUNT_ID`, using your AWS account ID.

Never commit `.env`, credentials, Terraform state or saved plans.

When deploying from a fork, review the repository URL and allowed
source repositories in `gitops/retail-store/`.

### Provision the persistent foundation

```bash
bash scripts/bootstrap-state.sh

terraform -chdir=terraform/bootstrap/identity init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="region=${AWS_REGION}" \
  -backend-config="key=${TF_STATE_KEY_IDENTITY}"

terraform -chdir=terraform/bootstrap/registry init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="region=${AWS_REGION}" \
  -backend-config="key=${TF_STATE_KEY_REGISTRY}"
```

Review and apply each Terraform configuration:

```bash
terraform -chdir=terraform/bootstrap/identity plan
terraform -chdir=terraform/bootstrap/identity apply

terraform -chdir=terraform/bootstrap/registry plan
terraform -chdir=terraform/bootstrap/registry apply
```

### Configure GitHub Actions

```bash
bash scripts/configure-github.sh

gh workflow run validate-aws-oidc.yml \
  --repo "$GITHUB_REPOSITORY" --ref main
```

Confirm successful OIDC federation before publishing or deploying.

## Deploy

All disposable AWS infrastructure operations are executed through
GitHub Actions using temporary AWS credentials obtained through OIDC.

Workflows can be dispatched from the GitHub Actions interface or
from a local terminal using the commands below.

```bash
git switch main
git pull --ff-only origin main
source .env
```

### 1. Publish application images

Required for the initial deployment if the release images have not
already been published to ECR.

```bash
gh workflow run publish-build.yml \
  --repo "$GITHUB_REPOSITORY" --ref main

gh run watch --repo "$GITHUB_REPOSITORY" --exit-status
```

Select the newly dispatched publishing run when prompted.
Confirm successful completion before proceeding.

### 2. Deploy the AWS environment

```bash
gh workflow run deploy-environment.yml \
  --repo "$GITHUB_REPOSITORY" --ref main

gh run watch --repo "$GITHUB_REPOSITORY" --exit-status
```

Select the deployment run and confirm successful completion.

The workflow provisions EKS, installs Argo CD and the AWS Load
Balancer Controller, deploys the application, configures DNS
and verifies HTTPS connectivity.

## Verify

```bash
gh workflow run verify-deployment.yml \
  --repo "$GITHUB_REPOSITORY" --ref main

gh run watch --repo "$GITHUB_REPOSITORY" --exit-status

curl -fsS -o /dev/null -w '%{http_code}\n' \
  "https://${APP_DOMAIN}/"
```

Select the verification run when prompted.

The application should return HTTP 200.

## Destroy

```bash
gh workflow run destroy-environment.yml \
  --repo "$GITHUB_REPOSITORY" --ref main

gh run watch --repo "$GITHUB_REPOSITORY" --exit-status
```

Select the destruction run and confirm successful completion.

The workflow removes application DNS, Kubernetes workloads, the
application load balancer, EKS and associated disposable infrastructure.

The persistent Terraform foundation, ECR images, hosted zone and
ACM certificate are retained for subsequent deployments.

Do not run `terraform destroy` for routine environment teardown.

AWS charges may apply to persistent resources even when EKS is absent.

## Continuous application delivery

Pull requests trigger application builds, tests, container validation
and security scanning.

Merging relevant application or build changes into `main` triggers:

1. Container builds, vulnerability scanning and CycloneDX SBOM generation.
2. Publication of six AMD64 container images to private ECR.
3. Release manifest promotion using immutable Git commit SHA tags.
4. Argo CD application reconciliation when EKS is deployed.
5. Application deployment verification.

Application delivery does not provision a new EKS cluster.

Security scans are currently report-only.

## Future development

- Centralized Prometheus metrics collection.
- OpenTelemetry Collector and distributed tracing.
- Observability dashboards.
- Cloud security posture and workload protection.
- Runtime detection, security telemetry and incident response scenarios.

Existing application metrics and OpenTelemetry instrumentation are
preserved for future integration.

## Repository structure

| Directory              | Purpose                                    |
| ---------------------- | ------------------------------------------ |
| `.github/workflows/`   | CI/CD and infrastructure orchestration     |
| `.github/actions/`     | Reusable composite actions                 |
| `terraform/bootstrap/` | Persistent AWS foundation                  |
| `deploy/`              | EKS and platform configuration             |
| `gitops/`              | Argo CD application definitions            |
| `src/`                 | Application source, Helm charts and tests  |
| `scripts/`             | Bootstrap and engineering utilities        |
| `docs/`                | Architecture and operational documentation |

## Documentation

- [AWS bootstrap](docs/deployment/bootstrap.md)
- [EKS provisioning](docs/deployment/eks-provisioning.md)
- [Image publishing](docs/deployment/image-publishing.md)
- [AWS Load Balancer Controller](docs/deployment/aws-load-balancer-controller.md)
- [Developer guide](DEVELOPER_GUIDE.md)
- [Architecture decisions](docs/adr/)
- [Security engineering guides](docs/security/)
- [Original upstream documentation](docs/upstream/README.md) (historical reference)

## License

[MIT-0 License](LICENSE).

Based on the AWS Retail Store Sample App. Original upstream attribution
and third-party notices are preserved.

This project is intended for educational, research and security
experimentation purposes, not production use.
