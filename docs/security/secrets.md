# Secrets Scanning with Gitleaks

Part of the [DevSecOps security engineering guides](README.md).

The implemented configuration is maintained in [`.github/workflows/secrets.yml`](../../.github/workflows/secrets.yml). The repository configuration is the source of truth.

## Purpose

Secrets scanning identifies potentially exposed credentials in source code, configuration and version control history. Unlike SAST, which examines insecure code patterns, or SCA, which identifies vulnerable dependencies, secrets scanning focuses on sensitive values that could enable unauthorized access.

Removing a credential from the current source tree does not remove it from earlier commits. A historical exposure may remain relevant until the credential is revoked or rotated.

## Scanning scope

| Secret category         | Examples                                                  |
| ----------------------- | --------------------------------------------------------- |
| Cloud credentials       | AWS access keys, cloud service credentials                |
| API tokens              | Source control, SaaS and service API tokens               |
| Private keys            | SSH and cryptographic private keys                        |
| Application credentials | Database passwords, signing secrets                       |
| Historical exposures    | Credentials added and subsequently deleted in Git commits |

Gitleaks uses rules based on patterns, keywords and, where configured, entropy. A match is a potential exposure, not proof that a credential is valid or active. Generic passwords and custom token formats may require additional rules.

The example scans Git history reachable from fetched references. It does not scan uncommitted files, remote references that were not fetched, external secret stores, container layers or runtime environments. Use `gitleaks dir` for a separate filesystem scan where appropriate.

## GitHub Actions integration

The project implements `.github/workflows/secrets.yml`. This example runs on pull requests targeting `main` and on manual dispatch. The scanner version and action tags are example version choices, not claims of latest releases. Review supported versions and consider immutable image digests and action commit SHAs for production.

```yaml
name: Secrets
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
  gitleaks:
    name: Gitleaks Secrets Scanning
    runs-on: ubuntu-latest
    container:
      image: zricethezav/gitleaks:v8.24.2
    steps:
      - name: Check out code
        uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - name: Configure Git safe directory
        run: git config --global --add safe.directory "$GITHUB_WORKSPACE"
      - name: Run Gitleaks
        run: |
          mkdir -p reports
          gitleaks git \
            --log-opts="--all" \
            --redact=100 \
            --exit-code 0 \
            --report-format json \
            --report-path reports/gitleaks.json \
            .
      - name: Generate SARIF report
        run: |
          gitleaks git \
            --log-opts="--all" \
            --redact=100 \
            --exit-code 0 \
            --report-format sarif \
            --report-path reports/gitleaks.sarif \
            .
      - name: Upload secrets reports
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: gitleaks-reports
          path: reports/
          retention-days: 30
          if-no-files-found: error
```

### Configuration explained

| Setting              | Purpose                                                   |
| -------------------- | --------------------------------------------------------- |
| `fetch-depth: 0`     | Fetch complete history for available branches and tags    |
| `gitleaks git`       | Inspect Git patches and commit history                    |
| `--log-opts="--all"` | Include history reachable from local Git references       |
| `--redact=100`       | Request full redaction of detected secret values          |
| `--exit-code 0`      | Do not fail solely because findings exist                 |
| `--report-format`    | Produce JSON for analysis or SARIF for compatible tooling |
| `contents: read`     | Restrict workflow permissions                             |
| `if: always()`       | Attempt to retain diagnostic artifacts even after failure |

The example performs two scans for simplicity. This duplicates scanning work; a single scan with a carefully validated report conversion is an alternative. The workflow uploads SARIF as an artifact, not to GitHub code scanning.

### Troubleshooting containerized Git access

Git may reject a mounted checkout with `fatal: detected dubious ownership in repository`. The container user and workspace owner can differ. Checkout may configure a safe directory under a temporary HOME that is not available in later steps.

Configure the specific workspace as trusted before scanning:

```sh
git config --global --add safe.directory "$GITHUB_WORKSPACE"
```

Avoid trusting all repositories with `safe.directory '*'`. Only trust the intended checkout in the isolated CI environment.

A failed or partial scan is not evidence that no secrets exist. An artifact may still be uploaded after a scanner failure; always verify the job conclusion and scan logs.

## Operating model

Start in reporting mode to establish coverage and triage historical findings. Findings do not block the PR, but operational errors should remain visible. The example uses `--exit-code 0` for findings, not a blanket `continue-on-error` or `|| true`.

Treat reports as sensitive even when redaction is enabled. Validate the actual JSON and SARIF output of the selected scanner version with a harmless synthetic fixture before distributing reports. Metadata, commit messages, paths and contextual snippets may still expose sensitive information. For public repositories, avoid publishing raw reports until their safety and access model are established; use restricted storage or sanitized summaries instead. Consider `persist-credentials: false` on checkout when subsequent authenticated Git operations are unnecessary.

## Retrieving reports with GitHub CLI

Run from the target repository with authenticated `gh`:

```bash
gh pr checks --watch
gh run list --workflow secrets.yml --limit 5
```

Select the successful run associated with the intended commit. Replace the placeholder below with its numeric ID:

```bash
RUN_ID="REPLACE_WITH_RUN_ID"
```

Alternatively, set it interactively with `read -r RUN_ID`.

```bash
gh run view "$RUN_ID" --json status,conclusion,headSha,jobs
gh run view "$RUN_ID" --log
gh run download "$RUN_ID" --name gitleaks-reports --dir "/tmp/gitleaks-$RUN_ID"
REPORT="/tmp/gitleaks-$RUN_ID/gitleaks.json"
ls -lh "/tmp/gitleaks-$RUN_ID"
```

Verify both report files exist and the scan completed successfully. Review logs in a restricted environment; do not paste raw secret-bearing logs into public channels.

## Understanding JSON findings

The JSON report is an array of findings. Typical fields include:

| Field                          | Meaning                                                      |
| ------------------------------ | ------------------------------------------------------------ |
| `RuleID`                       | Detection rule identifier                                    |
| `Description`                  | Rule description                                             |
| `File`, `StartLine`, `EndLine` | Location in the scanned revision                             |
| `Commit`                       | Commit associated with the finding                           |
| `Date`                         | Commit date, not necessarily first exposure date             |
| `Entropy`                      | Randomness estimate, not a risk score                        |
| `Fingerprint`                  | Finding identifier useful for tracking or scoped suppression |
| `Secret`, `Match`              | Sensitive fields; avoid displaying or exporting              |

Fields can vary with scan mode and version. Gitleaks does not assign a universal CVSS severity to credentials. Risk depends on validity, privileges, exposure and affected systems.

## Practical analysis with jq

Validate report structure before counting. An empty array from a successful scan differs from an empty or malformed report after failure.

```bash
jq -e 'type == "array"' "$REPORT" >/dev/null
jq 'length' "$REPORT"
```

Count findings by detection rule:

```bash
jq 'group_by(.RuleID) | map({rule: .[0].RuleID, count: length}) | sort_by(-.count)' "$REPORT"
```

Identify files with the most findings:

```bash
jq 'group_by(.File) | map({file: .[0].File, count: length}) | sort_by(-.count)' "$REPORT"
```

Extract a minimal metadata-only triage view:

```bash
jq '[.[] | {rule: .RuleID, file: .File, line: .StartLine, commit: .Commit, fingerprint: .Fingerprint}]' "$REPORT"
```

Count distinct commits associated with findings:

```bash
jq '[.[].Commit | select(type == "string" and length > 0)] | unique | length' "$REPORT"
```

Review findings for a selected rule:

```bash
jq --arg rule 'aws-access-token' '[.[] | select(.RuleID == $rule) | {file: .File, line: .StartLine, commit: .Commit}]' "$REPORT"
```

Choose a rule ID actually present in the report. Finding counts are occurrences, not counts of unique or active credentials. Do not group by redacted secret values to estimate unique credentials.

Check for unexpected unredacted values without printing them (this is only a heuristic, not a complete safety check):

```bash
jq '[.[] | .Secret? | strings | select(length > 0 and . != "REDACTED" and (test("^\\*+$") | not))] | length' "$REPORT"
```

A nonzero result requires private investigation; zero does not establish that other fields or SARIF are safe. Prefer explicit field allowlists for shared summaries.

## Understanding SARIF

SARIF is a standardized static analysis interchange format. It includes tool metadata, rule identifiers, messages and source locations. Inspect only metadata when sharing output:

```bash
SARIF="/tmp/gitleaks-$RUN_ID/gitleaks.sarif"
jq '[.runs[] | .results[]?] | length' "$SARIF"
jq '[.runs[] | .results[]? | {rule: .ruleId, locations: [.locations[]? | .physicalLocation | {file: .artifactLocation.uri, line: .region.startLine}]}]' "$SARIF"
```

SARIF can contain sensitive messages and snippets. Do not assume it is safe because it uses a standard format.

## Educational use case: historical cloud credential exposure

Consider a hypothetical cloud credential committed to a configuration file and removed in a later revision. A scan of the current filesystem might miss it, whereas Git history scanning may identify the original exposure.

1. Identify the rule, file and commit without exposing the credential value.
2. Determine whether it is a real credential or synthetic test data through authorized internal records.
3. If real or plausibly active, revoke or rotate it promptly; do not attempt unauthorized authentication to test validity.
4. Review relevant access logs, permissions and affected systems.
5. Replace hardcoded credentials with workload identity or an appropriate secret manager.
6. Evaluate history cleanup in coordination with repository owners. History rewriting does not revoke credentials or remove copies already obtained.
7. Rescan and record remediation through the normal security tracking process.

## Limitations and enforcement

- Pattern matching can produce false positives and miss custom, encoded or otherwise unsupported secret formats.
- Git scanning covers reachable fetched history, not every copy of a repository or every external system.
- Historical findings may recur on every PR; distinguish new exposures from reviewed historical findings.
- A clean scan is not proof of absence of credentials.
- Use narrowly scoped, reviewed exceptions for confirmed false positives; avoid broad exclusions of source or configuration directories.

After establishing a baseline, consider a blocking scan for new PR commits and a separate scheduled or manual full-history audit. Use a nonzero finding exit code, such as `--exit-code 1`, for enforcement, and configure required checks in branch protection. Test the commit range, failure behavior and reporting with synthetic fixtures before enabling enforcement. Complement CI with pre-commit scanning, secret managers, short-lived credentials and runtime access monitoring.

## References

- [Gitleaks documentation](https://github.com/gitleaks/gitleaks)
- [Git safe.directory configuration](https://git-scm.com/docs/git-config#Documentation/git-config.txt-safedirectory)
- [GitHub checkout action](https://github.com/actions/checkout)
- [GitHub upload-artifact action](https://github.com/actions/upload-artifact)
- [GitHub CLI manual](https://cli.github.com/manual/)
- [jq manual](https://jqlang.org/manual/)
- [SARIF standard](https://sarifweb.azurewebsites.net/)
