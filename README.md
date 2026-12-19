![Banner](./docs/images/Cyber-Office-AWS-to-Cloud-Security.png)

# Disposable Cloud Infrastructure for Security Engineering

**Production-like workloads. Automated lifecycle. Vendor-agnostic security integration.**

Ever needed a realistic, disposable cloud environment to demonstrate a security platform, validate a security use case or develop a new detection capability?

This project provides a complete, production-like microservices retail application on AWS, backed by an automated DevSecOps and GitOps delivery architecture.

Designed for security architects, engineers and solution consultants, it provides a reusable infrastructure foundation for security demonstrations, proofs of concept, technical enablement and experimentation.

**Deploy. Integrate. Experiment. Destroy.**

## High-level overview

![Disposable Cloud Infrastructure for Security Engineering](./docs/images/security-engineering-overview.png)

The project implements the reusable infrastructure foundation. External security platforms such as CNAPP, SIEM and XDR can be integrated to address specific security use cases.

External security platform integrations are not included in the current implementation.

## Security use cases

| Domain        | Example use cases                                                             |
| ------------- | ----------------------------------------------------------------------------- |
| CNAPP         | Cloud posture, identity security, Kubernetes security and workload protection |
| SIEM          | Telemetry ingestion, security analytics and detection engineering             |
| XDR           | Workload monitoring, investigation and incident response                      |
| DevSecOps     | Application, infrastructure and software supply chain security                |
| Observability | Metrics, logs and distributed tracing                                         |

## Application

Based on the [AWS Retail Store Sample App](https://github.com/aws-containers/retail-store-sample-app), the environment provides a functional e-commerce application with five microservices, multiple programming languages, databases, caching and asynchronous messaging.

![Retail Store Application](./docs/images/screenshot.png)

**Reuse application engineering. Build security engineering.**

## Project architecture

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
    TF[Terraform] --> FOUNDATION[AWS Bootstrap Foundation]
    FOUNDATION --> ECR
    GH[GitHub Actions] --> EKS
    USER[Application Users] --> ALB[Application Load Balancer]
    ALB --> EKS
```

### Infrastructure lifecycle

| External prerequisites | Bootstrap foundation     | Disposable environment              |
| ---------------------- | ------------------------ | ----------------------------------- |
| AWS account            | S3 Terraform backend     | VPC and networking                  |
| GitHub repository      | GitHub OIDC provider     | Amazon EKS and EC2                  |
| Route 53 hosted zone   | IAM roles and policies   | Argo CD and ALB Controller          |
| ACM certificate        | Private ECR repositories | Application workloads and databases |
|                        |                          | Load balancer and application DNS   |

The bootstrap foundation survives routine environment destruction, allowing repeated deployments without rebuilding the delivery infrastructure.

Full decommissioning removes project-managed AWS resources while preserving external prerequisites.

## Engineering capabilities

- **CI/CD:** automated pull request validation, application builds, testing and image publishing.
- **GitOps:** declarative application delivery, release promotion, rollback and restoration through Argo CD.
- **Infrastructure as Code:** Terraform and eksctl with modular GitHub Actions workflows.
- **Identity security:** short-lived AWS credentials through GitHub OIDC federation.
- **Software supply chain:** immutable container image tags, vulnerability scanning and CycloneDX SBOM generation.
- **Infrastructure lifecycle:** automated deployment, verification, destruction and complete decommissioning.

Validation results and implementation limitations are documented in the [end-to-end acceptance report](docs/validation/e2e-acceptance.md).

## Integrated security controls

| Security domain                     | Tool      |
| ----------------------------------- | --------- |
| Infrastructure as Code security     | Checkov   |
| Secrets detection                   | Gitleaks  |
| Static application security testing | Semgrep   |
| Software composition analysis       | Trivy     |
| Container image security            | Trivy     |
| Software Bill of Materials          | CycloneDX |

Security scanning is currently implemented in report-only mode.

See the [security engineering documentation](docs/security/README.md) for implementation details and coverage limitations.

## Getting started

### Prerequisites

- AWS account with appropriate provisioning permissions.
- GitHub repository with Actions enabled and administrative access.
- Existing public Route 53 hosted zone and ACM certificate covering the application hostname in the EKS region.
- AWS region `us-east-1`.
- Git, Bash, GitHub CLI and mise.

### 1. Configure

Fork this repository and clone your fork.

```bash
git clone https://github.com/YOUR-OWNER/retail-store-devsecops.git
cd retail-store-devsecops

mise install awscli terraform jq

aws sts get-caller-identity
gh auth status

cp .env.example .env
vi .env
source .env
```

### 2. Bootstrap

Follow the [AWS bootstrap runbook](docs/deployment/bootstrap.md) to provision the Terraform backend, IAM resources and private ECR repositories.

Configure GitHub Actions using:

```bash
bash scripts/configure-github.sh

gh workflow run validate-aws-oidc.yml \
  --repo "$GITHUB_REPOSITORY" --ref main
```

Confirm successful OIDC federation before proceeding.

The GitOps manifests automatically reference the deploying GitHub repository.

Never commit credentials, private environment files, Terraform state or saved execution plans.

### 3. Publish application images

```bash
gh workflow run publish-build.yml \
  --repo "$GITHUB_REPOSITORY" --ref main
```

### 4. Deploy

```bash
gh workflow run deploy-environment.yml \
  --repo "$GITHUB_REPOSITORY" --ref main
```

The workflow provisions the Kubernetes environment, installs platform components, deploys the application and configures HTTPS access.

### 5. Verify

```bash
gh workflow run verify-deployment.yml \
  --repo "$GITHUB_REPOSITORY" --ref main
```

Verify application connectivity:

```bash
curl -fsS -o /dev/null -w '%{http_code}\n' \
  "https://${APP_DOMAIN}/"
```

The application should return HTTP 200.

### 6. Integrate and experiment

Onboard the environment to your security platform and explore your security use cases.

### 7. Destroy

```bash
gh workflow run destroy-environment.yml \
  --repo "$GITHUB_REPOSITORY" --ref main
```

The disposable environment is removed while the bootstrap foundation remains available for subsequent deployments.

All workflows can also be dispatched through the GitHub Actions interface.

Monitor each workflow and confirm successful completion before proceeding to the next operation:

```bash
gh run watch --repo "$GITHUB_REPOSITORY" --exit-status
```

Select the corresponding workflow run when prompted.

### Complete decommissioning

To remove the bootstrap foundation, including ECR images, IAM resources and Terraform state, follow the [complete decommissioning procedure](docs/deployment/bootstrap.md).

Full decommissioning permanently removes existing release images and rollback artifacts. Bootstrap and image publishing must be completed again before the next deployment.

External prerequisites and unrelated AWS resources are preserved.

AWS charges may apply to retained resources.

## Continuous application delivery

Pull requests trigger application validation and security scanning.

Merging relevant application or build changes into `main` triggers:

1. Container builds, vulnerability scanning and SBOM generation.
2. Publication of six AMD64 container images to private ECR.
3. Release promotion using immutable Git commit SHA tags.
4. Argo CD reconciliation when EKS is deployed.
5. Application deployment verification.

Application delivery does not provision a new EKS cluster. The AWS bootstrap foundation must be available for image publishing.

## Repository structure

| Directory                  | Purpose                                    |
| -------------------------- | ------------------------------------------ |
| `.github/workflows/`       | CI/CD and infrastructure orchestration     |
| `.github/actions/`         | Reusable composite actions                 |
| `terraform/aws/bootstrap/` | AWS bootstrap foundation                   |
| `deploy/`                  | Kubernetes platform configuration          |
| `gitops/`                  | Argo CD application definitions            |
| `src/`                     | Application source, Helm charts and tests  |
| `scripts/`                 | Bootstrap and engineering utilities        |
| `docs/`                    | Architecture and operational documentation |

## Documentation

| Subject                  | Reference                                                                       |
| ------------------------ | ------------------------------------------------------------------------------- |
| Security engineering     | [Security guides](docs/security/README.md)                                      |
| Architecture decisions   | [ADRs](docs/adr/)                                                               |
| Infrastructure bootstrap | [AWS bootstrap](docs/deployment/bootstrap.md)                                   |
| Container delivery       | [Image publishing](docs/deployment/image-publishing.md)                         |
| Kubernetes lifecycle     | [EKS provisioning](docs/deployment/eks-provisioning.md)                         |
| Application ingress      | [AWS Load Balancer Controller](docs/deployment/aws-load-balancer-controller.md) |
| Application engineering  | [Developer guide](DEVELOPER_GUIDE.md)                                           |
| Application capabilities | [Features](docs/features.md)                                                    |
| Architecture validation  | [End-to-end acceptance](docs/validation/e2e-acceptance.md)                      |

## What's next

- Prometheus, Grafana and OpenTelemetry integration.
- CNAPP onboarding and cloud security use cases.
- Kubernetes workload protection and eBPF-based runtime telemetry.
- SIEM and XDR integration.
- Detection engineering, investigation and response.

## License and attribution

[MIT-0 License](LICENSE).

Based on the AWS Retail Store Sample App. Original upstream attribution, third-party notices and [upstream documentation](docs/upstream/README.md) are preserved.

This project provides a production-like environment for security engineering, demonstrations and research. It is not intended for production use.
