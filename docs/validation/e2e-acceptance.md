# End-to-End Architecture Acceptance

## Objective

Validate the AWS Security Lab as a reproducible CI/CD and GitOps
platform for practical security engineering, with independently
managed application delivery, bootstrap infrastructure and
disposable application environment lifecycles.

## Engineering capabilities

| Capability                     | Implementation                               | Status                                 |
| ------------------------------ | -------------------------------------------- | -------------------------------------- |
| Continuous integration         | Automated PR validation                      | Validated                              |
| Continuous delivery            | Automatic image publishing                   | Validated                              |
| Documentation-only delivery    | PR validation without image publishing       | Validated                              |
| Software supply chain security | Checkov, Gitleaks, Semgrep and Trivy         | Report-only                            |
| Software inventory             | CycloneDX image SBOMs                        | Validated                              |
| Immutable artifacts            | Private ECR and full Git SHA tags            | Validated                              |
| Identity federation            | GitHub Actions OIDC                          | Validated                              |
| Infrastructure as Code         | Terraform and eksctl                         | Validated                              |
| Workflow modularity            | Reusable composite actions                   | Validated on successful lifecycle runs |
| Declarative desired state      | Helm and Argo CD                             | Validated                              |
| GitOps initial synchronization | Argo CD                                      | Validated                              |
| Automatic application updates  | Release promotion and reconciliation         | Validated                              |
| GitOps rollback                | Restore previous image tags in Git           | Validated                              |
| Release restoration            | Restore latest desired release               | Validated                              |
| Automatic drift correction     | Argo CD self-healing                         | Configured; validation deferred        |
| Automated functional testing   | Cypress against AWS endpoint                 | Validated within test scope            |
| Reproducible environment       | Repeated deployment from retained bootstrap  | Validated                              |
| Routine destruction            | Automated disposable environment removal     | Validated                              |
| Full decommissioning           | Terraform destruction and S3 backend removal | Validated                              |
| Full reconstruction            | Bootstrap after complete decommissioning     | Validation deferred                    |

## Validation methodology

Validation combines successful workflow execution, independent AWS
resource inspection, Kubernetes verification through authorized
automation, browser confirmation and functional application tests.

Use the actual workflow run associated with the relevant commit.
Historical run IDs, account identifiers and resource identifiers
are intentionally excluded from this document.

## 1. Bootstrap and identity federation

Follow the [AWS bootstrap runbook](../deployment/bootstrap.md).

Validate:

- Dedicated encrypted and versioned S3 state backend.
- Independent identity and registry Terraform states.
- Six private ECR repositories with immutable image tags.
- GitHub repository configuration and main-only deployment environment.
- Positive OIDC federation for both AWS automation roles.
- Private ECR authentication without static AWS credentials in GitHub.

Positive federation and bootstrap provisioning were successful.

Negative authorization and concurrent state-lock contention
tests remain deferred.

## 2. Continuous integration

Create a pull request and monitor its checks:

```bash
gh pr checks --watch
```

The validated PR workflow includes seven checks:

| Check                 | Purpose                                          |
| --------------------- | ------------------------------------------------ |
| Semantic Pull Request | Conventional PR title validation                 |
| Hooks                 | Repository formatting and local quality controls |
| Project tests         | Affected builds, tests, lint and container tasks |
| Checkov               | Infrastructure configuration assessment          |
| Gitleaks              | Secrets detection                                |
| Semgrep               | Static application security testing              |
| Trivy SCA             | Dependency vulnerability assessment              |

Application CI also generates image vulnerability reports and
CycloneDX SBOMs for selected container projects.

Documentation-only pull requests completed successfully without
triggering unnecessary application image publishing.

A successful check does not imply absence of security findings.
See the [security engineering guides](../security/README.md).

## 3. Image publication and infrastructure deployment

Follow the [image publishing runbook](../deployment/image-publishing.md)
and [EKS provisioning runbook](../deployment/eks-provisioning.md).

From the repository root:

```bash
source .env

gh workflow run publish-build.yml \
  --repo "$GITHUB_REPOSITORY" --ref main

gh run watch --repo "$GITHUB_REPOSITORY" --exit-status
```

Verify the complete release image set in private ECR.

Deploy the disposable environment:

```bash
gh workflow run deploy-environment.yml \
  --repo "$GITHUB_REPOSITORY" --ref main

gh run watch --repo "$GITHUB_REPOSITORY" --exit-status
```

Select the appropriate run when prompted and confirm its success
before continuing.

The deployment workflow provisions EKS, installs Argo CD and the
AWS Load Balancer Controller, deploys the application from Git,
configures application DNS and validates HTTPS connectivity.

Repeated deployment from the retained bootstrap foundation
completed successfully.

## 4. Independent deployment verification

```bash
gh workflow run verify-deployment.yml \
  --repo "$GITHUB_REPOSITORY" --ref main

gh run watch --repo "$GITHUB_REPOSITORY" --exit-status

curl -fsS -o /dev/null -w '%{http_code}\n' \
  "https://${APP_DOMAIN}/"
```

The verification workflow checks Argo CD synchronization,
application health, expected Git revision, workload image
references, readiness and HTTPS connectivity.

The runtime verification steps are skipped when the EKS cluster
does not exist. Inspect logs to distinguish successful runtime
verification from a successful skip.

Application availability was confirmed with HTTP 200.

## 5. Functional application validation

Manual browser testing confirmed the core shopping and
checkout workflow.

Run the retained Cypress suite against the deployed endpoint:

```bash
source .env
bash scripts/e2e.sh "https://${APP_DOMAIN}"
```

Observed results:

| Metric         | Result |
| -------------- | -----: |
| Specifications |      5 |
| Total tests    |     20 |
| Passed         |     14 |
| Failed         |      0 |
| Pending        |      6 |

The six pending tests cover optional search functionality,
which was disabled.

This validates the exercised functional scenarios, not comprehensive
application coverage, performance or application security.

## 6. Automatic application delivery

Make a small, observable application source change in a feature
branch and submit a pull request.

The acceptance experiment changed the home page branding from
DevOps to DevSecOps.

After successful PR validation and merge into main, verify:

1. Automatic container build, scanning and SBOM generation.
2. Publication of six images using immutable source commit tags.
3. Automatic promotion of the desired application release in Git.
4. Argo CD reconciliation.
5. Successful automated deployment verification.
6. Visible application change in the browser.

Inspect the publishing workflow history and release manifest:

```bash
gh run list --workflow publish-build.yml --branch main

git switch main
git pull --ff-only origin main

git log --oneline -- src/app/chart/values-release.yaml
```

For HTML content verification, explicitly request HTML:

```bash
curl -fsS -H 'Accept: text/html' \
  "https://${APP_DOMAIN}/"
```

The source-to-website delivery cycle completed successfully
without manual workload deployment or EKS reprovisioning.

## 7. Declarative GitOps rollback and restoration

Identify the previous release manifest from Git history.
Confirm that all referenced image tags remain available in ECR.

Create a new branch and restore only the release manifest
from the selected previous promotion commit:

```bash
git switch main
git pull --ff-only origin main

git log --oneline -- src/app/chart/values-release.yaml

read -r -p "Previous release manifest commit: " RELEASE_COMMIT

git switch -c revert/application-release

git restore --source="$RELEASE_COMMIT" \
  -- src/app/chart/values-release.yaml

git diff
```

Submit the manifest-only change through the normal PR process.

After merging, verify that:

- Application source code remains unchanged.
- No new application images are built or published.
- Argo CD reconciles the previous image references.
- Independent deployment verification succeeds.
- The previous application behaviour is visible in the browser.

Repeat the procedure using the latest desired release manifest
to restore the current application version.

Both rollback and restoration completed successfully.
The browser confirmed both branding changes.

This experiment validates application release rollback, not
database migration reversal or persistent data recovery.

## 8. Routine environment destruction

Follow the destruction procedure in the
[EKS provisioning runbook](../deployment/eks-provisioning.md).

```bash
gh workflow run destroy-environment.yml \
  --repo "$GITHUB_REPOSITORY" --ref main

gh run watch --repo "$GITHUB_REPOSITORY" --exit-status
```

Independent AWS inspection confirmed removal of the inspected
disposable resources:

| Resource category                            | Result         |
| -------------------------------------------- | -------------- |
| EKS cluster                                  | Removed        |
| Project EC2 instances and VPC                | Removed        |
| Application load balancers and target groups | Removed        |
| NAT gateways and Elastic IPs                 | Removed        |
| EBS volumes and network interfaces           | Removed        |
| Active eksctl CloudFormation stacks          | None remaining |
| Cluster-prefixed IAM roles                   | None remaining |
| Application DNS record                       | Removed        |

The bootstrap state bucket, private ECR repositories, external
Route 53 hosted zone and ACM certificate remained available
after routine destruction.

These checks validate the inspected resource scope, not every
possible AWS resource or billing dimension.

## 9. Complete decommissioning

Follow the complete decommissioning procedure in the
[AWS bootstrap runbook](../deployment/bootstrap.md).

After successful disposable environment destruction:

- Review the registry and identity destruction plans.
- Verify that the GitHub OIDC provider has no external dependencies.
- Destroy the six ECR repositories and their stored images.
- Destroy the project IAM roles, policies and owned OIDC provider.
- Verify that both Terraform states are empty.
- Remove all state object versions and delete markers.
- Delete the dedicated S3 backend bucket.

Complete decommissioning was successful.

Independent AWS inventory confirmed the absence of the identified
project registry, identity and state backend resources.

The existing Route 53 hosted zone, issued ACM certificate and
unrelated AWS resources were preserved.

Full decommissioning permanently removes existing image rollback
artifacts and Terraform state history. GitHub configuration
is refreshed during the next bootstrap.

## 10. Deferred validation and known limitations

- Automatic Argo CD self-healing is configured, but deliberate
  live-state drift correction has not yet been tested.
- Reconstruction after complete bootstrap decommissioning
  remains to be validated.
- Local Kubernetes operator access is not yet configured.
- The infrastructure automation role has cluster-admin access
  and broad regional infrastructure permissions.
- Negative OIDC and deployment authorization tests are deferred.
- Concurrent Terraform state-lock contention is untested.
- Actual IMDS isolation and some platform add-on readiness and
  identity associations require further verification.
- Successful lifecycle paths were validated; exhaustive failure
  injection and recovery testing were not performed.
- Security assessments remain report-only.
- Scanner coverage, signed attestations, digest-based provenance
  and reproducible container builds require further validation.
- Observability and runtime security integrations are deferred.

## Conclusion

The AWS Security Lab has completed its foundational CI/CD,
GitOps and infrastructure lifecycle acceptance.

Automated application delivery, release rollback, release
restoration, repeatable environment deployment and complete
decommissioning have been demonstrated.

The platform provides a foundation for subsequent observability,
cloud security, Kubernetes runtime protection, eBPF security
telemetry and detection engineering.

It is an educational and experimental environment, not a
production-ready security architecture.
