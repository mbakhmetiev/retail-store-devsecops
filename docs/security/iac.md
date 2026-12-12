# Practical DevSecOps — Infrastructure as Code Security with Checkov

Part of the [DevSecOps security engineering guides](README.md).

The implemented configuration is maintained in [`.github/workflows/iac.yml`](../../.github/workflows/iac.yml). The repository configuration is the source of truth.

## 1. Overview

Infrastructure as Code (IaC) security scanning identifies insecure configuration before infrastructure is provisioned. Unlike SAST, which analyzes application code, or SCA, which identifies vulnerable dependencies, IaC scanning evaluates infrastructure definitions against security policies.

It complements cloud security posture management (CSPM), which evaluates deployed resources and configuration drift. A passing static scan is not proof that deployed infrastructure is secure.

## 2. Scope and detection methodology

Checkov is an open-source policy-based scanner that evaluates resource attributes and, where supported, relationships between resources.

| Framework      | Input                                     | Typical security checks                                             |
| -------------- | ----------------------------------------- | ------------------------------------------------------------------- |
| Terraform      | HCL resource and module definitions       | Encryption, public access, IAM, network exposure                    |
| Kubernetes     | YAML manifests                            | Privileged workloads, root execution, capabilities, resource limits |
| Helm           | Charts rendered into Kubernetes manifests | Workload security configuration                                     |
| Dockerfile     | Container build instructions              | Non-root users, insecure build practices                            |
| GitHub Actions | Workflow YAML                             | Excessive permissions, unsafe workflow patterns                     |

These are examples of policy categories, not guarantees that every policy exists or applies in every scanner version. Dockerfile checks do not replace container image vulnerability scanning.

## 3. GitHub Actions integration

The project implements `.github/workflows/iac.yml`:

```yaml
name: IaC Security

on:
  pull_request:
    branches:
      - main
    types:
      - opened
      - synchronize
      - reopened
  workflow_dispatch:

permissions:
  contents: read

jobs:
  checkov:
    name: Checkov IaC Scanning
    runs-on: ubuntu-latest

    container:
      image: bridgecrew/checkov:3.2.0

    steps:
      - name: Check out code
        uses: actions/checkout@v4

      - name: Run Checkov
        run: |
          mkdir -p reports

          checkov \
            --directory . \
            --framework terraform kubernetes helm dockerfile github_actions \
            --soft-fail \
            --output json \
            --output sarif \
            --output-file-path reports/checkov.json,reports/checkov.sarif

      - name: Upload IaC security reports
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: checkov-reports
          path: reports/
          retention-days: 30
          if-no-files-found: error
```

This example uses a fixed Checkov version for reproducibility, not a claim that it is the latest or safest release. Review supported versions and action runtime compatibility before adopting it; production workflows should consider immutable image digests and action commit SHAs.

| Option                     | Purpose                                                         |
| -------------------------- | --------------------------------------------------------------- |
| `--directory .`            | Discover supported configuration files from the repository root |
| `--framework`              | Select the five configuration frameworks explicitly             |
| `--soft-fail`              | Run in reporting mode without blocking on policy violations     |
| `--output`                 | Generate JSON and SARIF in one scan                             |
| `--output-file-path`       | Map output formats to their corresponding paths                 |
| `if: always()`             | Attempt artifact upload even when an earlier step fails         |
| `if-no-files-found: error` | Fail artifact upload if no matching files exist                 |

No cloud credentials are required for this source-level scan. The workflow does not provision infrastructure. A shallow checkout is sufficient for analyzing the current configuration snapshot.

## 4. Retrieving reports with GitHub CLI

Prerequisites: authenticated `gh`, repository access and `jq` installed locally. Run commands from a local checkout.

```bash
gh auth status
gh pr checks --watch
gh run list --workflow iac.yml --limit 10
```

Choose the run ID corresponding to the desired commit or pull request:

Enter the numeric run ID when prompted:

```bash
read -r RUN_ID
```

Inspect execution and filter relevant diagnostics:

```bash
gh run view "$RUN_ID" --log
gh run view "$RUN_ID" --log | \
  grep -Ei 'error|warning|warni|failed|parsing|helm|terraform|kubernetes'
```

Download into a fresh directory to avoid mixing results from different runs:

```bash
REPORT_DIR=$(mktemp -d)
gh run download "$RUN_ID" \
  --name checkov-reports \
  --dir "$REPORT_DIR"
ls -lh "$REPORT_DIR"
REPORT="$REPORT_DIR/checkov.json"
```

Expected artifacts: `checkov.json` and `checkov.sarif`. Validate both before analysis:

```bash
jq empty "$REPORT"
jq empty "$REPORT_DIR/checkov.sarif"
```

## 5. Understanding Checkov reports

A JSON report may be a single framework object or an array of framework objects. The following queries support both shapes.

| Field                          | Meaning                              |
| ------------------------------ | ------------------------------------ |
| `check_type`                   | Framework associated with the report |
| `summary.passed`               | Successful policy evaluations        |
| `summary.failed`               | Failed policy evaluations            |
| `summary.skipped`              | Skipped policy evaluations           |
| `summary.parsing_errors`       | Reported parsing errors              |
| `results.failed_checks`        | Detailed failed evaluations          |
| `check_id`, `check_name`       | Policy identifier and description    |
| `resource`                     | Affected infrastructure resource     |
| `file_path`, `file_line_range` | Source location                      |
| `guideline`                    | Remediation reference, when provided |

A failed evaluation is not necessarily a unique vulnerability. The same policy may fail on many resources, and overlapping framework scans may report the same underlying configuration. Severity metadata may be unavailable depending on version and integration.

SARIF is a standardized format suitable for compatible security analysis platforms. Uploading SARIF as an artifact does not automatically publish findings to GitHub code scanning.

## 6. Practical JSON analysis with jq

### Summary per framework

```bash
jq '
  (if type == "array" then .[] else . end) |
  {
    framework: .check_type,
    summary: .summary
  }
' "$REPORT"
```

### Aggregated statistics

```bash
jq '
  [ (if type == "array" then .[] else . end) | .summary ] |
  {
    passed: (map(.passed // 0) | add),
    failed: (map(.failed // 0) | add),
    skipped: (map(.skipped // 0) | add),
    parsing_errors: (map(.parsing_errors // 0) | add)
  }
' "$REPORT"
```

These totals count evaluations, not distinct resources. Missing counters are treated as zero for aggregation only; inspect the original summaries to distinguish absent metadata from actual zero counts.

### Failed security checks

```bash
jq '
  (if type == "array" then .[] else . end) |
  .results.failed_checks[]? |
  {
    check_id,
    check_name,
    resource,
    file_path,
    file_line_range
  }
' "$REPORT"
```

### Most frequently violated security policies

```bash
jq '
  [
    (if type == "array" then .[] else . end) |
    .results.failed_checks[]?
  ] |
  group_by(.check_id) |
  map({
    check_id: .[0].check_id,
    check_name: .[0].check_name,
    count: length
  }) |
  sort_by(.count) | reverse
' "$REPORT"
```

Frequency helps identify systemic configuration problems, but does not measure risk.

### Filter findings by framework

```bash
jq --arg framework terraform '
  (if type == "array" then .[] else . end) |
  select(.check_type == $framework) |
  .results.failed_checks[]? |
  {check_id, check_name, resource, file_path}
' "$REPORT"
```

### Investigate a specific policy

```bash
jq --arg policy CKV_AWS_24 '
  (if type == "array" then .[] else . end) |
  .results.failed_checks[]? |
  select(.check_id == $policy) |
  {check_id, check_name, resource, file_path, file_line_range, guideline}
' "$REPORT"
```

### Inspect parsing errors and skipped checks

```bash
jq '
  (if type == "array" then .[] else . end) |
  {framework: .check_type,
   parsing_errors: .results.parsing_errors,
   skipped: [.results.skipped_checks[]? |
     {check_id, resource, file_path, suppress_comment}]}
' "$REPORT"
```

### Export a compact CSV for triage

```bash
jq -r '
  ["framework","policy","description","resource","file"],
  ((if type == "array" then .[] else . end) |
   .check_type as $framework |
   .results.failed_checks[]? |
   [$framework,.check_id,.check_name,.resource,.file_path]) |
  @csv
' "$REPORT" > "$REPORT_DIR/findings.csv"
```

### Inspect SARIF results

```bash
jq '.runs[] | {tool: .tool.driver.name, results: (.results | length)}' \
  "$REPORT_DIR/checkov.sarif"
```

## 7. Educational use case: unrestricted SSH access

Consider a hypothetical Terraform security group allowing TCP port 22 from `0.0.0.0/0`. A policy such as `CKV_AWS_24` may identify unrestricted SSH ingress.

Investigate the affected resource and source lines, then determine whether the group is attached to an internet-reachable workload. Restrict ingress to approved sources or remove SSH exposure in favor of a managed access mechanism. Re-run the scan and verify the corresponding policy no longer fails. Validate the deployed configuration separately.

This is an illustrative scenario, not an actual scan result. A policy violation alone does not establish exploitability.

## 8. Coverage validation and troubleshooting

A green workflow is not sufficient evidence of a complete scan. Verify that expected frameworks appear in the report, inspect parsing errors and skipped checks, and compare discovered resources against the intended infrastructure scope. Missing framework results may indicate absent inputs, discovery limitations or failed processing.

### External Terraform modules

A warning that an external module could not be downloaded may indicate that its internal resources were not evaluated. To extend coverage, consider adding:

```bash
--download-external-modules true
```

This requires access to the relevant module sources. Review module provenance, version constraints and network access. Verify successful resolution in logs rather than assuming the flag guarantees complete coverage. For environment-specific evaluation, consider scanning a Terraform plan exported with `terraform show -json` using Checkov's `terraform_plan` framework. Plans can contain sensitive values and must be protected.

### Helm rendering

Raw Helm templates are not ordinary Kubernetes YAML. Ensure the scanner can render the charts, resolve chart dependencies and use appropriate values. Default values may not represent the deployment environment. For explicit environment-specific coverage, render a trusted chart separately:

```bash
helm template example ./chart -f ./values.yaml > /tmp/rendered.yaml
checkov --file /tmp/rendered.yaml --framework kubernetes --soft-fail
```

The paths above are illustrative. Verify rendering succeeds before scanning. Protect rendered manifests if they contain sensitive values.

### Operational failures

`--soft-fail` is intended for reporting, not as evidence of scanner health. Checkov may tolerate some parsing or processing errors. Artifact upload with `if-no-files-found: error` detects missing artifacts but not partial reports or a missing second format. For stronger assurance, validate both expected files, JSON structure, framework coverage and parsing-error policy in CI. Test failure behavior explicitly for the chosen scanner version.

## 9. From reporting to enforcement

Start by establishing a baseline and triaging findings. Prioritize internet exposure, excessive privileges, sensitive data exposure and insecure workload execution according to actual deployment context. Assign owners and track remediation. Document justified exceptions with scope, rationale and expiry.

After validating scanner coverage, remove `--soft-fail` to block on failed checks, or adopt a tested selective policy gate using version-supported options. Avoid blanket suppressions. Protect the workflow and scanner configuration with code review, and configure required status checks in branch protection. Test both a deliberately insecure fixture and a corrected fixture before enforcing the gate.

Reports can expose infrastructure details and source snippets. Restrict artifact access, inspect reports before public sharing, and apply an appropriate retention policy. Do not commit raw scan reports containing sensitive data.

## 10. Place in the DevSecOps lifecycle

IaC scanning complements SAST, SCA, secrets detection, container image scanning and SBOM generation. Extend static analysis with deployment admission policies, CSPM, runtime workload protection and drift detection. Scan the configuration that will actually be deployed, not only its source templates.

## References

- [Checkov documentation](https://www.checkov.io/)
- [Checkov source and releases](https://github.com/bridgecrewio/checkov)
- [GitHub CLI manual](https://cli.github.com/manual/)
- [GitHub Actions documentation](https://docs.github.com/en/actions)
- [jq manual](https://jqlang.org/manual/)
- [Helm documentation](https://helm.sh/docs/)
