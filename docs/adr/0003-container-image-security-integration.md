# ADR-0003: Container Image Security Integration

## Status

Accepted — application CI and release publishing integration validated.

## Context

Source-level security scanners run independently, but container scanning requires the actual image produced by the build. GitHub-hosted jobs do not share a local Docker image store. Nx task caching may also skip image creation.

## Decision

Integrate Trivy image scanning into the existing application CI job immediately after Nx container builds. Encapsulate scanning in `.github/actions/container-scan/action.yml`, accepting explicit image references. Select affected container projects for pull requests and all container projects for manual execution. Build with full commit SHA tags, `--load=true`, `--push=false` and `--skip-nx-cache`. Retain Docker layer caching. Verify image existence and restrict Trivy to the Docker image source. Produce JSON and SARIF reports in reporting mode.

## Alternatives

- Independent workflow rebuilding images: duplicates work and may scan a different build.
- Transfer image archives between jobs: preserves images but adds storage and transfer overhead.
- Publish to an intermediate registry: introduces credentials, registry infrastructure and pre-scan publishing.

## Consequences

The build and scanner share the Docker daemon, avoiding image transfers and duplicate builds. The composite action is reused by application CI and ECR publishing workflows. Scanning increases application CI duration; findings do not block builds at this stage. Docker socket access is privileged and must remain confined to trusted execution environments. The publishing workflow pushes the same locally built image that was assessed, without rebuilding. SHA tags identify source revisions but are not immutable image digests.

## Validation

Manual application CI, application-code pull requests and
automatic release publishing have completed successfully.

Container vulnerability reports and CycloneDX SBOMs are generated
before publication of the six application and load-generator images.

Security findings remain nonblocking. Successful execution does not
establish complete scanner coverage or absence of vulnerabilities.

See the [security engineering guides](../security/README.md)
and [architecture acceptance report](../validation/e2e-acceptance.md).
