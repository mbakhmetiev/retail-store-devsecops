# End-to-End Tests

Cypress functional tests for an existing Retail Store application endpoint.

## Docker

Run from the repository root with the AWS environment deployed:

```bash
source .env
bash scripts/e2e.sh "https://${APP_DOMAIN}"
```

Alternatively, from `src/e2e`:

```bash
bash scripts/run-docker.sh https://your-application.example.com
```

Use `bash scripts/run-docker.sh -h` for available options.

## Yarn

From `src/e2e`:

```bash
yarn install
CYPRESS_BASE_URL="https://your-application.example.com" yarn cypress run
```

## Observability tests

The retained `scripts/assert-traces.sh` script checks distributed traces
against a configurable Jaeger API.

It is reserved for future observability integration.

AWS endpoint-based E2E validation remains pending.
