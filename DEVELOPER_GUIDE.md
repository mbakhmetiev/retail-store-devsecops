# Developer Guide

This document provides details regarding how to make changes to the repository.

## Getting started

Clone the repository then run `yarn install` in the root.

## Structure

The repository structure is as follows:

TODO

## Using mise

Configuration files for [`mise`](https://mise.jdx.dev/) are provided. If you install it you can set up a development environment with all dependencies like so:

```
mise install
```

The alternative is to install all the dependencies manually.

## Using nx

The [nx](https://nx.dev/) build system is used to provide a consistent experience across the various projects in the mono repo.

You can run `nx` using `yarn nx`. Common tasks include:

- `yarn nx build`: Builds a component
- `yarn nx test`: Runs unit tests
- `yarn nx test:integration`: Runs integration tests
- `yarn nx serve`: Runs a component so it can be accessed locally on port 8080
- `yarn nx container`: Builds a container image

You can run these for a single component:

```
yarn nx test ui
```

Or for a group, for example this would run unit tests for all application services:

```
yarn nx run-many -t test --projects=tag:service
```

The `service` tag is applied to all application components.

## Building container images

You can build container images for a single component:

```
yarn nx container ui
```

Or for all the components in parallel:

```
yarn nx run-many -t container --projects=tag:service
```

You can customize the image tags like so:

```
yarn nx run-many -t container --projects=tag:service --tags 1234567890.dkr.ecr.us-west-2.amazonaws.com/aws-containers/retail-store-sample-{projectName}:example
```

### Publishing images

You can publish the images by using the `publish` configuration and specifying an appropriate tag. For example to publish to an Amazon ECR private repository it would look something like this:

```
yarn nx container ui --configuration publish --tags 1234567890.dkr.ecr.us-west-2.amazonaws.com/aws-containers/retail-store-sample-{projectName}:example
```

Note: For ECR you must have created the repositories for the images you are trying to publish.

## Local development and testing

The project retains Docker Compose and Kubernetes-based development
and testing mechanisms from the upstream application.

### Docker Compose

Each application component provides its own Docker Compose
configuration alongside its source code.

To run the UI independently:

```bash
yarn nx compose:up ui
```

To stop it:

```bash
yarn nx compose:down ui
```

### Full application environment

From the repository root, initialize a temporary local database
password:

```bash
export DB_PASSWORD="$(openssl rand -hex 24)"
```

Start the application:

```bash
yarn compose:up
```

Stop the application:

```bash
yarn compose:down
unset DB_PASSWORD
```

Keep the password available for the lifetime of the local Compose
environment. Do not commit generated credentials to the repository.

### Distributed tracing

The full application can also be started with OpenTelemetry and Jaeger:

```bash
docker compose \
  -f src/app/docker-compose.yml \
  -f src/app/compose.override.yaml \
  -f src/app/docker-compose.tracing.yml \
  up --build --detach --wait
```

Set DB_PASSWORD before starting this environment.

To stop it:

```bash
docker compose \
  -f src/app/docker-compose.yml \
  -f src/app/compose.override.yaml \
  -f src/app/docker-compose.tracing.yml \
  down
```

### Local Kubernetes testing

The project retains kind and Helmfile for local Kubernetes testing.

The application releases are defined in:

- src/app/helmfile.yaml

The Helmfile supports environment-specific image tags and UI
NodePort configuration.

Render the E2E configuration without deploying resources:

```bash
IMAGE_TAG=e2e NODE_PORT=30000 \
  helmfile -f src/app/helmfile.yaml template --skip-tests
```

Rendering may include Kubernetes Secret resources. Do not publish
unfiltered manifest output.

The complete Kubernetes E2E procedure, including image building,
loading images into kind and running functional tests, is defined
in the [E2E workflow](.github/workflows/e2e-test.yml).

### End-to-end testing

The manually triggered E2E workflow retains four testing configurations:

- Standalone UI with Docker Compose.
- Full application with distributed tracing.
- Full application with search enabled.
- Kubernetes deployment using kind and Helmfile.

Existing Cypress tests, tracing assertions and load generation
capabilities are retained.

### AWS deployment

Local development tooling is independent of the AWS environment
lifecycle.

AWS application delivery uses GitHub Actions, private Amazon ECR,
Amazon EKS, the umbrella Helm chart and Argo CD.

### Retired tooling

Tilt, the obsolete slim Helmfile configuration and the associated
legacy password generation mechanism have been removed.

Docker Compose, Helmfile, kind, Nx, application Helm charts and
existing E2E testing mechanisms remain supported.
