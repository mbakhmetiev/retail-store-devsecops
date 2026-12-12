# Developer Guide

This guide covers application development, testing and packaging.

AWS infrastructure deployment and destruction are documented in
[README.md](README.md).

## Development environment

Prerequisites:

- Git, Bash and mise.
- Docker Engine with Buildx.
- GNU envsubst.

Install the repository-managed tools and dependencies:

```bash
mise install
corepack enable
yarn install --immutable
```

The project uses Nx to orchestrate application engineering tasks
across Java, Go and TypeScript services.

## Application builds

List available projects:

```bash
yarn nx show projects
```

Build all application services:

```bash
yarn nx run-many -t build --projects=tag:service --parallel=1
```

Build an individual service:

```bash
yarn nx build catalog
```

## Application tests

Run application tests, integration tests and linting:

```bash
yarn nx run-many \
  -t lint,test:integration,test \
  --projects=tag:service
```

Run integration tests for an individual service:

```bash
yarn nx run cart:test:integration
```

Docker must be running for integration tests that use Testcontainers.
These tests provision their own temporary dependencies.

For fresh execution without cached results, append:

```text
--skip-nx-cache --outputStyle=stream
```

## Container builds

List container-enabled projects:

```bash
yarn nx show projects --with-target=container
```

Build an individual container image:

```bash
yarn nx run catalog:container \
  --load=true \
  --push=false \
  --tags=retail-store-sample-catalog:dev
```

Official release images are built and published by GitHub Actions.

## Helm validation

Validate the application chart:

```bash
helm lint src/app/chart \
  -f src/app/chart/values-stateful.yaml \
  -f src/app/chart/values-lab.yaml \
  -f src/app/chart/values-release.yaml
```

Render the application configuration without provisioning AWS resources:

```bash
helm template retail-store src/app/chart \
  --namespace retail-store \
  -f src/app/chart/values-stateful.yaml \
  -f src/app/chart/values-lab.yaml \
  -f src/app/chart/values-release.yaml
```

The deployment workflow supplies the environment-specific image
repositories, application hostname and certificate ARN.

## End-to-end testing

The retained Cypress test suite can target an existing application
endpoint.

With the AWS environment deployed:

```bash
source .env
bash scripts/e2e.sh "https://${APP_DOMAIN}"
```

See [E2E tests](src/e2e/README.md) for additional options.

AWS endpoint-based E2E validation has completed successfully:
14 tests passed, none failed and six optional search tests were
pending because search functionality was disabled.

See the [architecture acceptance report](docs/validation/e2e-acceptance.md)
for the validation scope and limitations.

## Contribution workflow

1. Create a feature or fix branch from the latest main.
2. Implement and validate the changes.
3. Commit using conventional commit messages.
4. Open a pull request.
5. Review CI and security assessment results before merging.

Lefthook manages local repository hooks.
GitHub Actions performs application validation, security scanning,
container packaging and release delivery.

## Development principles

- Reuse application engineering.
- Build security engineering.
- Keep AWS deployment logic centralized in GitHub Actions.
- Preserve the separation between persistent and disposable resources.
- Never commit credentials, environment secrets or Terraform state.
