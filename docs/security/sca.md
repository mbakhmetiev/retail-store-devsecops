# Software Composition Analysis (SCA) with Trivy

Part of the [DevSecOps security engineering guides](README.md).

The implemented configuration is maintained in [`.github/workflows/sca.yml`](../../.github/workflows/sca.yml). The repository configuration is the source of truth.

## Purpose

SCA inventories third-party dependencies and matches discovered package names and versions against vulnerability intelligence. It helps identify known security issues in direct and transitive dependencies before software is packaged and deployed.

Unlike SAST, SCA does not analyze application logic for insecure coding patterns. A dependency vulnerability match does not establish that the affected functionality is reachable or exploitable.

## Scanning scope

Ecosystem Typical dependency inputs

---

Go `go.mod`, `go.sum`
Java / Maven `pom.xml` and resolved dependency metadata
Node.js / Yarn `package.json`, `yarn.lock`
Node.js / npm `package-lock.json`
Python Supported requirements and lockfiles

The example scans the repository root (`.`) with vulnerability scanning enabled. Exact coverage depends on supported file formats, lockfiles and dependency resolution. Trivy is useful because it supports multiple ecosystems, machine-readable reporting and complementary container image scanning. This workflow does not enable secret or IaC scanning, and is not a license compliance assessment.

## GitHub Actions integration

The project implements `.github/workflows/sca.yml`. The workflow runs on pull requests targeting `main` and on manual dispatch. The scanner version and action tags are illustrative pinned-version choices, not claims of latest releases; review supported versions and pin immutable digests or commit SHAs where required.

```yaml
name: SCA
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
  trivy:
    name: Trivy SCA
    runs-on: ubuntu-latest
    container:
      image: aquasec/trivy:0.67.2
    steps:
      - name: Check out code
        uses: actions/checkout@v4
      - name: Run Trivy SCA
        run: |
          mkdir -p reports

          trivy fs \
            --scanners vuln \
            --exit-code 0 \
            --format json \
            --output reports/trivy-sca.json \
            .
      - name: Display vulnerability report
        run: |
          trivy convert \
            --scanners vuln \
            --format table \
            reports/trivy-sca.json
      - name: Generate SARIF report
        run: |
          trivy convert \
            --format sarif \
            --output reports/trivy-sca.sarif \
            reports/trivy-sca.json
      - name: Upload SCA reports
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: trivy-sca-reports
          path: reports/
          retention-days: 30
          if-no-files-found: error
```

The workflow scans once and converts the JSON into a readable table and SARIF. `--exit-code 0` makes vulnerability findings nonblocking; execution failures are not deliberately suppressed. The vulnerability database is refreshed at scan time, so results can change without a source-code change.

JSON is the primary analysis format; SARIF supports integration with security platforms. Uploading SARIF as an artifact does not automatically ingest it into GitHub code scanning. Reports are retained for 30 days. A green check means the workflow succeeded, not that the software is secure.

## Retrieve reports with GitHub CLI

Install `gh` and `jq`, authenticate with `gh auth login`, and run from a local checkout. Select the intended repository explicitly and identify the run matching your PR and commit.

```bash
REPO=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
gh pr checks --watch -R "$REPO"
gh run list -R "$REPO" --workflow sca.yml --limit 5
# Enter the run ID from the listing:
read -r RUN_ID
REPORT_DIR="/tmp/trivy-sca-$RUN_ID"
gh run view "$RUN_ID" -R "$REPO"
gh run view "$RUN_ID" -R "$REPO" --log
# For failed runs:
gh run view "$RUN_ID" -R "$REPO" --log-failed
# List available artifacts:
gh api "repos/$REPO/actions/runs/$RUN_ID/artifacts" \
  --jq '.artifacts[] | {name, size_in_bytes, expired}'
gh run download "$RUN_ID" -R "$REPO" \
  --name trivy-sca-reports --dir "$REPORT_DIR"
ls -lh "$REPORT_DIR"
REPORT="$REPORT_DIR/trivy-sca.json"
jq empty "$REPORT"
```

Expected artifacts: `trivy-sca.json` and `trivy-sca.sarif`. Verify the repository selection before running the commands, especially in a fork. Treat reports as potentially sensitive because they may reveal source paths and security weaknesses.

## Analyze results with jq

```bash
# Total vulnerability occurrences
jq '[.Results[]? | .Vulnerabilities[]?] | length' "$REPORT"
# Unique vulnerability identifiers (not occurrences)
jq '[.Results[]? | .Vulnerabilities[]? | .VulnerabilityID] | unique | length' "$REPORT"
# Severity distribution
jq '[.Results[]? | .Vulnerabilities[]?] | group_by(.Severity) | map({severity: .[0].Severity, count: length})' "$REPORT"
# Findings per target and ecosystem
jq '.Results[]? | {target: .Target, type: .Type, vulnerabilities: (.Vulnerabilities // [] | length)}' "$REPORT"
# Critical and high findings with package and remediation details
jq '.Results[]? | .Target as $target | .Vulnerabilities[]? | select(.Severity == "CRITICAL" or .Severity == "HIGH") | {target: $target, id: .VulnerabilityID, package: .PkgName, installed: .InstalledVersion, fixed: .FixedVersion, severity: .Severity}' "$REPORT"
# Occurrences with a reported fixed version
jq '[.Results[]? | .Vulnerabilities[]? | select((.FixedVersion // "") != "")] | length' "$REPORT"
```

An occurrence is a vulnerability match in a particular dependency context; the same identifier can occur across several services or versions. A reported fixed version is a remediation candidate, not proof that upgrading is compatible. An empty fixed version does not prove that no mitigation exists.

## Understand the report

`Results` groups findings by target and ecosystem. Each `Vulnerabilities` entry contains a vulnerability identifier (CVE or another advisory ID), package name, installed version, severity and, when available, fixed version and advisory references. One identifier can appear in several dependency contexts; distinguish occurrences from unique IDs. Severity is not a measure of application-specific exploitability. An empty fixed version does not prove that no mitigation exists.

## Educational use case: vulnerable transitive dependency

Suppose a scanner identifies a HIGH severity advisory in a library introduced by a framework. Determine which direct dependency introduces it, whether the affected version is packaged and whether the vulnerable functionality is reachable. Review the advisory, available fixes, exploit intelligence and exposure. Use ecosystem tools such as `mvn dependency:tree`, `yarn why <package>` or `go mod graph` to investigate the dependency chain. Upgrade the direct dependency or apply a compatible supported override, run tests and rescan the resulting artifact.

## Validate coverage

Inspect logs for dependency resolution warnings, particularly Maven parent POMs, BOMs and transitive dependencies. Compare detected targets against expected manifests. A target with zero findings is not equivalent to an undiscovered target. Use `--list-all-pkgs` when package inventory is required. Image scanning and SBOM generation complement source-level coverage.

```bash
gh run view "$RUN_ID" -R "$REPO" --log > "$REPORT_DIR/scan.log"
grep -Ei 'warn|error|maven|pom|dependenc|yarn|golang' "$REPORT_DIR/scan.log"
```

## Risk-based enforcement

Begin in report-only mode and define risk-based thresholds after coverage is understood. Consider severity, exploitability, exposure, fix availability and justified exceptions. A later policy could use `--severity HIGH,CRITICAL --exit-code 1`, but this is a blunt threshold, not a complete risk model. Preserve full reports separately if enforcement filters findings. Scan the exact built image before publication and periodically reassess deployed software as vulnerability intelligence changes.

## References

- [Trivy filesystem scanning](https://trivy.dev/latest/docs/target/filesystem/)
- [Trivy reporting](https://trivy.dev/latest/docs/configuration/reporting/)
- [GitHub CLI run commands](https://cli.github.com/manual/gh_run)
- [jq manual](https://jqlang.org/manual/)
