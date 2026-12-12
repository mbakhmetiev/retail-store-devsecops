# End-to-End Architecture Acceptance

## Objective

Validate the AWS Security Lab as a reproducible, automated
CI/CD and GitOps environment with independently managed
persistent infrastructure, disposable infrastructure and
application delivery lifecycles.

## Engineering capabilities

| Engineering principle          | Implementation                                    | Status                            |
| ------------------------------ | ------------------------------------------------- | --------------------------------- |
| Continuous integration         | Automated PR validation                           | Validated                         |
| Continuous delivery            | Automatic image publishing                        | Validated                         |
| Software supply chain security | Checkov, Gitleaks, Semgrep, Trivy, CycloneDX SBOM | Implemented                       |
| Immutable artifacts            | Private ECR and Git SHA tags                      | Validated                         |
| Identity federation            | GitHub Actions OIDC                               | Validated                         |
| Infrastructure as Code         | Terraform and eksctl                              | Validated                         |
| Declarative desired state      | Helm and Argo CD                                  | Validated                         |
| GitOps initial synchronization | Argo CD                                           | Validated                         |
| Automatic application updates  | Release promotion and reconciliation              | Pending                           |
| Automatic drift correction     | Argo CD self-healing                              | Pending                           |
| GitOps rollback                | Restore previous desired release in Git           | Pending                           |
| Disposable infrastructure      | Automated deployment and destruction              | Validated                         |
| Resource cleanup               | Independent AWS inventory                         | Validated for inspected resources |
| Lifecycle separation           | Persistent foundation and disposable EKS          | Validated                         |
| Workflow modularity            | 16 reusable composite actions                     | Validated on lifecycle runs       |
| Reproducible deployment        | Destroy and recreate from Git                     | Pending                           |
| Security enforcement           | CI security assessments                           | Report-only                       |

## Previous validation evidence

Validation performed on December 11-12, 2026.

| Workflow            | Run ID      | Duration | Result |
| ------------------- | ----------- | -------- | ------ |
| Publish Build       | 48885634383 | —        | Passed |
| Deploy Environment  | 48888914540 | 23m 50s  | Passed |
| Verify Deployment   | 48894470586 | 50s      | Passed |
| Destroy Environment | 48897671439 | 16m 53s  | Passed |

Independent AWS inventory confirmed the removal of the inspected
disposable infrastructure and application DNS record.

The Terraform state bucket, six private ECR repositories,
Route 53 hosted zone and ACM certificate were retained.

## Acceptance test checklist

- [x] Verify clean AWS baseline.
- [ ] Validate documentation-only pull request.
- [ ] Reproduce the complete AWS environment.
- [ ] Independently verify application deployment.
- [ ] Validate functional shopping and checkout.
- [ ] Validate application change through a pull request.
- [ ] Verify automatic image publishing and release promotion.
- [ ] Verify Argo CD reconciliation.
- [ ] Validate automatic drift correction.
- [ ] Validate GitOps rollback.
- [ ] Destroy the disposable environment.
- [ ] Independently verify resource cleanup.
- [ ] Verify persistent infrastructure preservation.

## Known limitations

- Security scanning is currently report-only.
- Local Kubernetes operator access is not yet configured.
- GitOps update, drift correction and rollback require runtime validation.
- Observability and runtime security integrations are deferred.

## Future engineering

Following architecture acceptance, development will focus on:

- Prometheus metrics and monitoring.
- OpenTelemetry and distributed tracing.
- Cloud security posture management.
- Kubernetes workload and runtime protection.
- eBPF-based security telemetry.
- Security detection engineering.
- Incident investigation and response.
