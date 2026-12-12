# DevSecOps Security Engineering

The AWS Security Lab integrates automated security assessment
throughout the software delivery lifecycle.

The objective is not simply to execute security scanners, but to
understand their detection capabilities, validate coverage,
interpret findings and develop risk-based remediation strategies.

## Security architecture

```mermaid
flowchart TD
    SOURCE[Application and Infrastructure Source Code]
    SOURCE --> IAC[Checkov - IaC Security]
    SOURCE --> SECRET[Gitleaks - Secrets Detection]
    SOURCE --> SAST[Semgrep - SAST]
    SOURCE --> SCA[Trivy - SCA]
    SOURCE --> BUILD[Container Build]
    BUILD --> SCAN[Trivy - Image Security]
    BUILD --> SBOM[CycloneDX SBOM]
    SCAN --> REPORTS[Security Assessment Artifacts]
    SBOM --> REPORTS
    IAC --> REPORTS
    SECRET --> REPORTS
    SAST --> REPORTS
    SCA --> REPORTS
    REPORTS --> REVIEW[Security Analysis and Remediation]
    SCAN --> RELEASE[Main Branch Release Publication]
    SBOM --> RELEASE
    RELEASE --> ECR[Private Amazon ECR]
    ECR --> EKS[GitOps Deployment on Amazon EKS]
```

## Implemented security controls

| Control                                  | Tool              | Engineering guide                           |
| ---------------------------------------- | ----------------- | ------------------------------------------- |
| Infrastructure as Code security          | Checkov           | [IaC security](iac.md)                      |
| Secrets detection                        | Gitleaks          | [Secrets scanning](secrets.md)              |
| Static application security testing      | Semgrep           | [SAST](sast.md)                             |
| Software composition analysis            | Trivy             | [SCA](sca.md)                               |
| Container image vulnerability assessment | Trivy             | [Container security](container-security.md) |
| Software component inventory             | Trivy / CycloneDX | [SBOM](sbom.md)                             |

## Delivery lifecycle integration

Source-level security workflows run on pull requests targeting
main and support manual execution.

Application CI builds and scans affected container projects.
Manual application CI execution evaluates all container projects.

The release publishing workflow builds all container images,
scans them and generates SBOMs before authenticating to Amazon ECR
and publishing the same locally built images.

Container image scanning and SBOM generation are implemented as
reusable composite actions shared by application CI and release
publication.

## Implementation references

| Component            | Configuration                                                       |
| -------------------- | ------------------------------------------------------------------- |
| IaC security         | [iac.yml](../../.github/workflows/iac.yml)                          |
| Secrets scanning     | [secrets.yml](../../.github/workflows/secrets.yml)                  |
| SAST                 | [sast.yml](../../.github/workflows/sast.yml)                        |
| SCA                  | [sca.yml](../../.github/workflows/sca.yml)                          |
| Application CI       | [pr.yaml](../../.github/workflows/pr.yaml)                          |
| Release delivery     | [publish-build.yml](../../.github/workflows/publish-build.yml)      |
| Artifact publication | [artifacts.yaml](../../.github/workflows/artifacts.yaml)            |
| Container security   | [Composite action](../../.github/actions/container-scan/action.yml) |
| SBOM generation      | [Composite action](../../.github/actions/sbom/action.yml)           |

## Security assessment artifacts

| Artifact                | Format         |
| ----------------------- | -------------- |
| checkov-reports         | JSON, SARIF    |
| gitleaks-reports        | JSON, SARIF    |
| semgrep-reports         | JSON, SARIF    |
| trivy-sca-reports       | JSON, SARIF    |
| trivy-container-reports | JSON, SARIF    |
| cyclonedx-sbom-reports  | CycloneDX JSON |

All reports have a configured retention period of 30 days.

Use the individual engineering guides for report retrieval,
coverage analysis, finding interpretation and remediation examples.

## Reporting and enforcement

Security scanners currently operate in report-only mode.
A successful CI check does not establish that the application
is free of vulnerabilities, exposed secrets or misconfigurations.

Report availability does not guarantee complete scanner coverage.
Review execution logs, parsing errors, skipped checks and
the actual inputs evaluated by each scanner.

SARIF files are uploaded as artifacts. Automatic ingestion into
GitHub code scanning is not currently configured.

SBOMs provide software inventory information and complement
vulnerability assessment. They are not signed attestations.

Security reports may contain sensitive implementation details.
Review reports before sharing them outside authorized environments.

Future enforcement should be introduced using validated scanner
coverage, risk-based policies and reviewed security exceptions.

## Security engineering roadmap

- Cloud security posture management (CSPM).
- Kubernetes security posture management (KSPM).
- Kubernetes admission control and workload protection.
- Cloud identity and entitlement security.
- Linux and Kubernetes runtime security.
- eBPF-based security telemetry.
- Security detection engineering.
- Incident investigation and response.

These capabilities are future development objectives,
not currently implemented security controls.

See the [architecture acceptance report](../validation/e2e-acceptance.md)
for validated platform capabilities and known limitations.
