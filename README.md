![Banner](./docs/images/Cyber-Office-AWS-to-Cloud-Security.png)

# AWS Security Lab

A reproducible AWS security engineering lab for practical DevSecOps,
cloud security, observability, Kubernetes workload protection,
runtime security and detection engineering.

The project provides a validated CI/CD and GitOps foundation with
automated application delivery, immutable container artifacts,
on-demand infrastructure provisioning and complete decommissioning.

Based on the [AWS Retail Store Sample App](https://github.com/aws-containers/retail-store-sample-app),
it retains upstream application engineering capabilities while extending
the platform for security experimentation.

**Reuse application engineering. Build security engineering.**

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

The infrastructure is organized into three resource lifecycles:

| External prerequisites | Bootstrap foundation       | Disposable environment                   |
| ---------------------- | -------------------------- | ---------------------------------------- |
| AWS account            | S3 Terraform state backend | VPC and networking                       |
| GitHub repository      | GitHub OIDC provider       | Amazon EKS and EC2                       |
| Route 53 hosted zone   | IAM roles and policies     | Argo CD and ALB Controller               |
| ACM certificate        | Private ECR repositories   | Application workloads and databases      |
|                        |                            | Application load balancer and DNS record |

The bootstrap foundation survives routine environment destruction
but can be removed through full decommissioning. External prerequisites
remain outside the project-managed infrastructure lifecycle.

![Retail Store Application](./docs/images/screenshot.png)

## Engineering capabilities

| Capability                                              | Status                          |
| ------------------------------------------------------- | ------------------------------- |
| Automated CI and pull request validation                | Validated                       |
| Continuous application delivery                         | Validated                       |
| Modular GitHub Actions workflows                        | Validated                       |
| Terraform and eksctl infrastructure provisioning        | Validated                       |
| AWS identity federation through OIDC                    | Validated                       |
| Immutable container artifacts and release promotion     | Validated                       |
| Declarative GitOps deployment and application updates   | Validated                       |
| GitOps rollback and release restoration                 | Validated                       |
| Automated application and end-to-end testing            | Validated                       |
| Disposable environment lifecycle                        | Validated                       |
| Complete AWS decommissioning                            | Validated                       |
| IaC, secrets, SAST, SCA and container security scanning | Implemented; report-only        |
| CycloneDX SBOM generation                               | Validated                       |
| Automatic GitOps drift correction                       | Configured; validation deferred |
| Reconstruction after full decommissioning               | Validation deferred             |

See the [architecture acceptance report](docs/validation/e2e-acceptance.md)
for validation procedures, results and limitations.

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

## Bootstrap

Complete this section for a new environment or after full decommissioning.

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

When deploying from a fork, the Argo CD Application and AppProject
automatically use the repository identified by `GITHUB_REPOSITORY`.

Both GitOps manifests are rendered and validated before infrastructure
provisioning. The AppProject permits only the deploying repository.
No manual modification of the GitOps templates is required.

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

## Decommission

For complete project removal, first destroy the disposable environment
and verify that no dependent application infrastructure remains.

The bootstrap decommissioning procedure removes:

- All project ECR repositories and container images.
- Project IAM roles and policies.
- The GitHub OIDC provider, provided it has no external dependencies.
- All Terraform state versions, lock history and the S3 backend.

Follow the [complete decommissioning procedure](docs/deployment/bootstrap.md)
for the required safety checks and destruction order.

The existing Route 53 hosted zone, ACM certificate and unrelated AWS
resources must be preserved.

Full decommissioning permanently removes existing release images and
rollback artifacts. Run Bootstrap and publish application images again
before the next deployment.

Do not use full decommissioning for routine environment destruction.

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
- Kubernetes runtime protection and eBPF-based security telemetry.
- Security detection engineering, investigation and incident response.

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
- [Architecture acceptance report](docs/validation/e2e-acceptance.md)
- [Architecture decisions](docs/adr/)
- [Security engineering guides](docs/security/README.md)
- [Original upstream documentation](docs/upstream/README.md) (historical reference)

## License

[MIT-0 License](LICENSE).

Based on the AWS Retail Store Sample App. Original upstream attribution
and third-party notices are preserved.

This project is intended for educational, research and security
experimentation purposes, not production use.
