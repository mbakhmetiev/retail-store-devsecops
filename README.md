![Banner](./docs/images/Cyber-Office-AWS-to-Cloud-Security.png)

# Disposable Cloud-Native Infrastructure for End-to-End Security Scenarios

This project builds upon the [AWS Retail Store Sample App](https://github.com/aws-containers/retail-store-sample-app).

A reusable cloud-native engineering project designed to provision, deploy, secure, observe and destroy application environments for practical cybersecurity experimentation and validation.

The project uses the AWS Retail Store Sample App as a reference microservices application and extends it with automated DevSecOps pipelines, Infrastructure as Code, GitOps delivery and end-to-end security scenarios.

> **Project status:** Active development. Continuous integration, software supply chain security, persistent AWS bootstrap and private ECR image publishing have been implemented and validated. Automated disposable VPC and Amazon EKS provisioning and destruction have also been validated. Automated Argo CD platform bootstrap and initial runtime readiness have also been validated. Next milestones: validate destruction with Argo CD installed, then implement application ingress and GitOps application delivery.

## Objectives

- Provision reproducible and disposable cloud-native infrastructure.
- Implement an automated source-to-runtime DevSecOps lifecycle.
- Integrate security controls throughout the software supply chain.
- Deploy containerized microservices using Kubernetes and GitOps.
- Provide realistic workloads for cloud security and runtime security experimentation.
- Generate application activity and security telemetry for detection and response scenarios.
- Minimize infrastructure costs through repeatable deployment and destruction.
- Document architectural decisions, implementation procedures and validation results.

## Target Architecture

The target architecture combines four complementary engineering domains:

- **Application engineering:** Microservices, application builds, testing and containerization.
- **DevSecOps:** Automated CI, security scanning, artifact management and GitOps delivery.
- **Cloud infrastructure:** Terraform-managed persistent AWS foundation and eksctl/CloudFormation-managed disposable Amazon EKS infrastructure.
- **Security engineering:** Cloud security posture, workload protection, runtime security, detection and response.

```mermaid
flowchart TD
    DEV[Source Code] --> CI[GitHub Actions CI]
    CI --> SEC[Security Validation]
    SEC --> BUILD[Container Build]
    BUILD --> SCAN[Image Scanning and SBOM]
    SCAN --> PUBLISH[Manual Image Publishing]
    PUBLISH --> ECR[Private Amazon ECR]
    ECR -. Image references .-> GITOPS[GitOps Desired State]
    GITOPS --> ARGO[Argo CD]
    ARGO --> EKS[Amazon EKS]

    TF[Terraform] --> FOUNDATION[Persistent AWS Foundation]
    FOUNDATION --> ECR
    FOUNDATION --> LIFECYCLE[GitHub Actions Infrastructure Lifecycle]
    LIFECYCLE --> EKSC[eksctl / CloudFormation]
    EKSC --> AWS[Disposable VPC and Networking]
    EKSC --> EKS
    LIFECYCLE --> HELM[Helm Platform Bootstrap]
    HELM --> ARGO
    AWS --> EKS

    USER[Application Users] --> ALB[Application Load Balancer]
    ALB --> EKS

    EKS --> TELEMETRY[Security and Application Telemetry]
    AWS --> TELEMETRY
    TELEMETRY --> SOC[Security Monitoring and Response]
```

This diagram represents the target architecture rather than the currently deployed environment.

## Reference Application

The project is based on the [AWS Retail Store Sample App](https://github.com/aws-containers/retail-store-sample-app), a distributed retail application designed to demonstrate containerized application architectures.

![Retail Store Application](./docs/images/screenshot.png)

### Application Architecture

![Application Architecture](./docs/images/architecture.png)

The application provides multiple independent microservices, heterogeneous technology stacks, persistence backends, application observability and load generation capabilities.

| Component                               | Technology           | Description                    |
| --------------------------------------- | -------------------- | ------------------------------ |
| [UI](./src/ui/)                         | Java / Spring Boot   | Storefront user interface      |
| [Catalog](./src/catalog/)               | Go                   | Product catalog API            |
| [Cart](./src/cart/)                     | Java / Spring Boot   | Shopping cart API              |
| [Orders](./src/orders/)                 | Java / Spring Boot   | Order management API           |
| [Checkout](./src/checkout/)             | TypeScript / NestJS  | Checkout orchestration         |
| [Load Generator](./src/load-generator/) | Load testing tooling | Application traffic generation |

The application also provides:

- Multiple persistence backend options.
- Prometheus metrics and OpenTelemetry tracing.
- Docker Compose and Kubernetes deployment capabilities.
- Functional and end-to-end testing.
- Distributed tracing and load testing.
- Additional application features for experimentation.

See the [application features documentation](./docs/features.md) for additional information.

## Technology Stack

| Domain                              | Technology                          |
| ----------------------------------- | ----------------------------------- |
| Cloud provider                      | Amazon Web Services                 |
| Infrastructure as Code              | Terraform / eksctl / CloudFormation |
| Container orchestration             | Amazon EKS / Kubernetes             |
| Container builds                    | Docker / Buildx                     |
| Build orchestration                 | Nx                                  |
| Continuous integration              | GitHub Actions                      |
| Container registry                  | Amazon ECR                          |
| Artifact delivery                   | GitHub Actions / Amazon ECR         |
| GitOps deployment                   | Argo CD                             |
| Application packaging               | Helm                                |
| Application ingress                 | AWS Load Balancer Controller        |
| TLS                                 | AWS Certificate Manager             |
| Cloud authentication                | GitHub Actions OIDC / AWS IAM       |
| Static application security testing | Semgrep                             |
| Software composition analysis       | Trivy                               |
| Secrets detection                   | Gitleaks                            |
| Infrastructure as Code security     | Checkov                             |
| Container vulnerability scanning    | Trivy                               |
| Software component inventory        | CycloneDX SBOM                      |
| Application observability           | Prometheus / OpenTelemetry          |

The technology stack includes both existing upstream capabilities and planned integrations.

## DevSecOps Lifecycle

The project follows a source-to-runtime security model.

### Continuous Integration

Pull requests automatically trigger incremental application validation using GitHub Actions and Nx.

The CI architecture includes:

- Semantic pull request validation.
- Repository formatting and linting checks.
- Application builds.
- Unit and integration testing.
- Container build validation.
- Optional full application baseline validation.

Dedicated security workflows provide:

- Static Application Security Testing (SAST) with Semgrep.
- Software Composition Analysis (SCA) with Trivy.
- Secrets detection with Gitleaks.
- Infrastructure as Code (IaC) scanning with Checkov.

Reusable composite actions provide container vulnerability scanning and CycloneDX SBOM generation. Security findings are currently report-only; successful workflow execution does not imply the absence of vulnerabilities or exposed secrets.

### Artifact Delivery

The artifact delivery pipeline is implemented and validated. Publishing is manually triggered from `main` through the `Publish Build` GitHub Actions workflow.

1. Build all six Linux AMD64 container images using Nx and Docker Buildx.
2. Scan the locally built images with Trivy.
3. Generate CycloneDX Software Bills of Materials (SBOMs).
4. Authenticate to AWS using GitHub Actions OIDC and temporary IAM credentials.
5. Tag and push the same assessed images to private Amazon ECR without rebuilding.
6. Associate published images with their full source Git commit SHA using immutable tags.

All six repositories have been independently verified following the first successful publication ([workflow run](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47297758385)). ECR stores OCI image indexes; the cart index has been verified to reference an AMD64 image and a Docker attestation manifest.

Manual publishing provides explicit control over application versions, avoids unnecessary builds on documentation-only commits and limits registry storage growth. Existing immutable tags cannot be overwritten with different images. Partial publication failures are not automatically recovered: previously published images remain in ECR, and a rerun may encounter an immutable tag conflict.

> We have deliberately chosen safety and simplicity over automated recovery.

See the [image publishing runbook](./docs/deployment/image-publishing.md) for execution, validation and recovery procedures. Updating the GitOps desired state remains a planned capability.

### Continuous Deployment

Argo CD is automatically installed through Helm after EKS provisioning and Kubernetes infrastructure verification. The pinned chart version is `10.20.4`, with a minimal non-HA configuration stored in `deploy/argocd/values.yaml`. The API server is exposed through a ClusterIP Service only; no Argo CD ingress is configured.

Argo CD will reconcile the desired application state with the workloads running on Amazon EKS. Application definitions, AppProject restrictions, synchronization, drift correction and rollback have not yet been implemented or validated.

Application deployment will reuse existing Helm charts and introduce environment-specific configuration where required.

## Disposable Infrastructure

The infrastructure lifecycle is designed to support temporary security experimentation environments.

The target lifecycle consists of:

```mermaid
flowchart LR
    A[Provision] --> B[Deploy]
    B --> C[Validate]
    C --> D[Experiment]
    D --> E[Destroy]
    E -. Repeat .-> A
```

The project distinguishes between persistent foundational resources and disposable workload infrastructure. The AWS bootstrap foundation is implemented: encrypted and versioned S3 remote state with native locking, GitHub OIDC federation, a repository-scoped ECR publishing role and six private ECR repositories. Identity and registry resources use independent Terraform states. A dedicated infrastructure deployment role is also implemented. Existing Route 53 and ACM resources will be reused; application DNS and HTTPS integration remain planned. See the [AWS bootstrap runbook](./docs/deployment/bootstrap.md).

| Persistent Foundation    | Disposable Environment             |
| ------------------------ | ---------------------------------- |
| Source code repositories | VPC and networking                 |
| Terraform remote state   | Amazon EKS cluster                 |
| GitHub OIDC federation   | Kubernetes worker nodes            |
| ECR repositories         | Application workloads              |
|                          | Argo CD platform                   |
| DNS hosted zone          | Application load balancer          |
| TLS certificate          | Application DNS record             |
|                          | Environment-specific data services |

### Validated EKS lifecycle

GitHub Actions provisions and destroys standard EKS using eksctl and CloudFormation, independently of the persistent Terraform states. Both workflows are manually dispatched from `main` and use temporary AWS credentials through the dedicated infrastructure environment.

The validated configuration uses Kubernetes 1.36, two availability zones, a single NAT gateway and three private AMD64 `t3.medium` worker nodes with encrypted gp3 storage. The infrastructure role has cluster-wide administrative access through EKS access entries; human Kubernetes access is deferred.

| Operation                                                                                       | Result                                                           | Duration |
| ----------------------------------------------------------------------------------------------- | ---------------------------------------------------------------- | -------- |
| [Provision EKS](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47398940784) | Successful; three Ready nodes and eight running core system pods | 23m 08s  |
| [Destroy EKS](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47405069686)   | Successful; no remaining cluster or active project stacks        | 14m 49s  |

Post-destruction checks found no active project-tagged EC2 instances, EBS volumes or VPCs. Both persistent Terraform roots reported no changes. These checks do not exclude untagged orphan resources; NAT gateways and Elastic IPs were not independently checked in the final cycle. Metrics Server readiness was not verified before teardown.

See the [EKS provisioning runbook](./docs/deployment/eks-provisioning.md) for configuration, execution, IAM troubleshooting, validation and known limitations.

### Validated Argo CD bootstrap

The [first combined EKS and Argo CD deployment](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47640047294) succeeded on 6 December 2026 in 19m 12s. The Argo CD installation step took approximately 52 seconds. Helm reported release revision 1 as `deployed`; four long-running pods were Ready with zero restarts, the Redis initialization pod completed, all five Services were ClusterIP, and all three Argo CD CRDs were registered.

The platform uses upstream RBAC and default resource settings. NetworkPolicy enforcement and sustained resource utilization have not been validated. Destruction with Argo CD installed remains pending. See the [Argo CD bootstrap runbook](./docs/deployment/argocd-bootstrap.md).

Future application-level destruction must account for Kubernetes-managed AWS resources and their dependencies, including load balancers, storage and application DNS records.

## Security Scenarios

The environment is intended to support practical security engineering scenarios across the application and infrastructure lifecycle.

| Security Domain       | Example Scenarios                                                     |
| --------------------- | --------------------------------------------------------------------- |
| Application Security  | Source code vulnerabilities, dependency risks and exposed secrets     |
| Software Supply Chain | Container vulnerabilities, SBOM analysis and artifact traceability    |
| CSPM                  | Cloud infrastructure misconfigurations and security posture           |
| CIEM                  | Excessive permissions and cloud identity risks                        |
| Kubernetes Security   | Workload configuration, RBAC and network security                     |
| CWPP                  | Container and workload protection                                     |
| Runtime Security      | Process activity, network connections and anomalous workload behavior |
| DSPM                  | Data exposure and sensitive data discovery                            |
| SIEM / XDR            | Telemetry collection, detection, investigation and response           |
| Security as Code      | Automated security validation and policy enforcement                  |

Existing application functional tests, distributed tracing and load generation capabilities will be evaluated for generating realistic workload activity and security telemetry.

Specific security scenarios and their validation procedures will be documented as they are implemented.

## Repository Structure

```text
.
├── .github/
│   ├── actions/          # Reusable composite actions
│   └── workflows/        # CI/CD workflows
│
├── deploy/
│    ├── argocd/
│    │   └── values.yaml
│    ├── aws-load-balancer-controller/
│    │   └── values.yaml
│    └── eks/
│        └── cluster.yaml.tpl
├── docs/
│   ├── adr/              # Architecture Decision Records
│   ├── deployment/       # AWS bootstrap and delivery runbooks
│   ├── security/         # Practical DevSecOps security guides
│   ├── images/           # Application diagrams and screenshots
│   └── upstream/         # Original upstream documentation
├── oss/                  # Open-source attribution tooling
├── samples/              # Application sample data
├── scripts/              # Automation and utility scripts
├── src/                  # Application source code
├── terraform/            # Infrastructure as Code
├── nx.json               # Build and task orchestration
└── README.md
```

The repository structure will evolve as infrastructure automation, security workflows and GitOps configuration are introduced.

## Engineering Approach

The project follows a progressive engineering methodology:

**Retain → Adapt → Remove → Introduce → Document**

Existing upstream capabilities are evaluated before introducing new implementation mechanisms.

Architectural decisions are documented through Architecture Decision Records (ADRs), while implementation procedures and validation results are recorded progressively.

The guiding principle is:

> Reuse application engineering. Build security engineering.

## Implementation Status

### Repository and Architecture

- [x] Establish upstream application baseline — v1.6.3.
- [x] Review repository structure and existing engineering mechanisms.
- [x] Define architectural decisions.
- [x] Remove upstream release automation.
- [x] Adapt end-to-end testing execution strategy.

### Continuous Integration

- [x] Validate local dependency installation.
- [x] Validate Nx project discovery and effective targets.
- [x] Adapt automatic pull request validation.
- [x] Introduce optional full application validation.
- [x] Validate GitHub Actions execution.
- [x] Validate full application builds and tests.
- [x] Validate container builds.

### Software Supply Chain Security

- [x] Introduce SAST workflow.
- [x] Introduce SCA workflow.
- [x] Introduce secrets scanning workflow.
- [x] Introduce IaC security scanning workflow.
- [x] Introduce container vulnerability scanning.
- [x] Introduce SBOM generation.
- [ ] Define security enforcement policies.

### Artifact Delivery

- [x] Configure GitHub Actions OIDC federation with AWS.
- [x] Provision private ECR repositories.
- [x] Implement manually triggered container publishing from `main`.
- [x] Validate publication of all six AMD64 images to private ECR.
- [x] Implement immutable Git commit SHA tagging.
- [x] Verify published OCI index digests for all six images.

Automated recovery from immutable tag conflicts and partial publication failures is deliberately deferred. Digest-based GitOps deployment and stronger artifact provenance verification remain future work.

### Infrastructure and GitOps

- [x] Establish Terraform foundational resources.
- [x] Provision AWS networking and Amazon EKS through GitHub Actions.
- [x] Validate three Ready worker nodes and infrastructure role Kubernetes administration.
- [x] Validate recovery from partial provisioning failure.
- [x] Validate full EKS destruction and persistent Terraform foundation preservation.
- [x] Automate Argo CD bootstrap with a pinned Helm chart.
- [x] Validate rendered manifests and initial Argo CD runtime readiness.
- [ ] Validate destruction with Argo CD installed — **next milestone**.
- [ ] Install and validate AWS Load Balancer Controller.
- [ ] Implement GitOps application delivery.
- [ ] Configure application ingress and HTTPS.
- [ ] Validate application deployment.
- [ ] Extend the validated infrastructure lifecycle to application deployment and teardown.
- [ ] Validate source-to-website promotion and GitOps rollback.

### Platform provisioning

- [x] Persistent AWS bootstrap infrastructure
- [x] GitHub Actions OIDC federation
- [x] Private ECR repositories and container image publishing
- [x] Automated EKS provisioning and destruction
- [x] Argo CD platform bootstrap
- [x] AWS Load Balancer Controller integration
- [x] Dedicated controller workload identity using IRSA
- [x] Disposable platform lifecycle validation
- [ ] Application deployment through Argo CD
- [ ] Application Load Balancer provisioning and reconciliation
- [ ] DNS and HTTPS integration
- [ ] GitOps release promotion and rollback
- [ ] End-to-end source-to-runtime lifecycle validation

### Security Validation

- [ ] Integrate cloud security monitoring.
- [ ] Integrate workload and runtime security.
- [ ] Integrate security telemetry and detection capabilities.
- [ ] Implement and document end-to-end security scenarios.

## Architecture Decision Records

| ADR                                                                 | Decision                                         | Status   |
| ------------------------------------------------------------------- | ------------------------------------------------ | -------- |
| [ADR-0001](./docs/adr/0001-reuse-upstream-ci.md)                    | Reuse upstream application and CI mechanisms     | Accepted |
| [ADR-0002](./docs/adr/0002-continuous-integration-and-delivery.md)  | Continuous Integration and Delivery Architecture | Accepted |
| [ADR-0003](./docs/adr/0003-container-image-security-integration.md) | Container image security integration             | Accepted |

Additional accepted decisions, including the separation of bootstrap identity and registry Terraform states (ADR-0004), are available in the [ADR directory](./docs/adr/).

## Documentation

- [Architecture Decision Records](./docs/adr/)
- [Upstream Application Documentation](./docs/upstream/README.md)
- [Application Features](./docs/features.md)
- [Developer Guide](./DEVELOPER_GUIDE.md)
- [AWS Load Balancer Controller](docs/deployment/aws-load-balancer-controller.md)

### Deployment runbooks

- [AWS bootstrap](./docs/deployment/bootstrap.md)
- [Private ECR image publishing](./docs/deployment/image-publishing.md)
- [Amazon EKS provisioning and destruction](./docs/deployment/eks-provisioning.md)
- [Argo CD platform bootstrap](./docs/deployment/argocd-bootstrap.md)

### Software supply chain security guides

- [Static application security testing](./docs/security/sast.md)
- [Software composition analysis](./docs/security/sca.md)
- [Secrets detection](./docs/security/secrets.md)
- [Infrastructure as Code security](./docs/security/iac.md)
- [Container image security](./docs/security/container-security.md)
- [Software Bills of Materials](./docs/security/sbom.md)

Additional deployment runbooks, security scenarios and validation procedures will be introduced progressively.

## Acknowledgements

This project builds upon the [AWS Retail Store Sample App](https://github.com/aws-containers/retail-store-sample-app).

The original application architecture, source code, testing mechanisms, Helm charts and associated engineering tooling provide the foundation for this security-focused project.

## License

This project is licensed under the [MIT-0 License](./LICENSE).

Original upstream licensing information and third-party dependency notices are preserved in the [upstream documentation](./docs/upstream/README.md) and associated attribution files.

**This project is intended for educational, research and security experimentation purposes only and is not intended for production use.**
