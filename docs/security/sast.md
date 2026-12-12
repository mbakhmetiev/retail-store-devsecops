# Static Application Security Testing (SAST) with Semgrep

Part of the [DevSecOps security engineering guides](README.md).

The implemented configuration is maintained in [`.github/workflows/sast.yml`](../../.github/workflows/sast.yml). The repository configuration is the source of truth.

## Purpose

SAST examines source code without executing the application. It detects potentially insecure patterns, including injection, unsafe file handling, cryptographic misuse and missing security controls. Rules may use syntax matching and data-flow analysis to identify how untrusted input reaches sensitive operations.

Unlike SCA, SAST focuses on how code is written rather than matching dependency versions against known vulnerabilities. It does not prove exploitability or replace dynamic testing and manual review.

## Scanning scope

---

Input Example security checks

---

Java, Go, Python, JavaScript and TypeScript Injection, unsafe APIs, path traversal

HTML and templates Missing integrity attributes, insecure output handling

Configuration and scripts Insecure settings and command execution patterns

---

Coverage depends on language support, rules, exclusions and parser success. The example scans `src/`; adapt that path to your layout. Root-level workflows and infrastructure files are outside this example scope. Raw Helm templates may not parse as YAML; use dedicated IaC tooling and rendered manifests for infrastructure checks.

Semgrep OSS is a useful starting point because it supports multiple languages, customizable rules and machine-readable reports without requiring an account.

## GitHub Actions integration

The project implements `.github/workflows/sast.yml`. The workflow runs on pull requests targeting `main` and on manual dispatch. The scanner version and action tags are illustrative pinned-version choices, not claims of latest releases; review supported versions and pin immutable digests or commit SHAs where required.

```yaml
name: SAST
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
  semgrep:
    name: Semgrep SAST
    runs-on: ubuntu-latest
    container:
      image: semgrep/semgrep:1.130.0
    steps:
      - name: Check out code
        uses: actions/checkout@v4
      - name: Run Semgrep
        run: |
          mkdir -p reports

          semgrep scan \
            --config p/default \
            --config p/owasp-top-ten \
            --metrics off \
            --json-output reports/semgrep.json \
            --sarif-output reports/semgrep.sarif \
            src/
      - name: Upload SAST reports
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: semgrep-reports
          path: reports/
          retention-days: 30
```

The workflow uses `p/default` and `p/owasp-top-ten` rule packs. `--metrics off` disables metrics reporting. Without `--error`, findings are nonblocking; omitting `--strict` allows recoverable parsing warnings. Fatal execution errors are not deliberately suppressed. Remote rule packs can change independently of the pinned scanner version.

JSON is the primary analysis format; SARIF supports integration with security platforms. Uploading SARIF as an artifact does not automatically ingest it into GitHub code scanning. Reports are retained for 30 days. A green check means the workflow succeeded, not that the software is secure.

## Retrieve reports with GitHub CLI

Install `gh` and `jq`, authenticate with `gh auth login`, and run from a local checkout. Select the intended repository explicitly and identify the run matching your PR and commit.

```bash
REPO=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
gh pr checks --watch -R "$REPO"
gh run list -R "$REPO" --workflow sast.yml --limit 5
# Enter the run ID from the listing:
read -r RUN_ID
REPORT_DIR="/tmp/semgrep-$RUN_ID"
gh run view "$RUN_ID" -R "$REPO"
gh run view "$RUN_ID" -R "$REPO" --log
# For failed runs:
gh run view "$RUN_ID" -R "$REPO" --log-failed
# List available artifacts:
gh api "repos/$REPO/actions/runs/$RUN_ID/artifacts" \
  --jq '.artifacts[] | {name, size_in_bytes, expired}'
gh run download "$RUN_ID" -R "$REPO" \
  --name semgrep-reports --dir "$REPORT_DIR"
ls -lh "$REPORT_DIR"
REPORT="$REPORT_DIR/semgrep.json"
jq empty "$REPORT"
```

Expected artifacts: `semgrep.json` and `semgrep.sarif`. Verify the repository selection before running the commands, especially in a fork. Treat reports as potentially sensitive because they may reveal source paths and security weaknesses.

## Analyze results with jq

```bash
# Total findings
jq '.results | length' "$REPORT"
# Severity distribution (native scanner labels)
jq '.results | group_by(.extra.severity) | map({severity: .[0].extra.severity, count: length})' "$REPORT"
# Rule distribution
jq '.results | group_by(.check_id) | map({rule: .[0].check_id, count: length})' "$REPORT"
# Finding locations and messages
jq '.results[] | {rule: .check_id, path, line: .start.line, severity: .extra.severity, message: .extra.message}' "$REPORT"
# Prioritize ERROR findings for manual review
jq '.results[] | select(.extra.severity == "ERROR") | {path, line: .start.line, metadata: .extra.metadata}' "$REPORT"
# Coverage and parsing warnings
jq '{scanned: (.paths.scanned | length), errors: (.errors | length)}' "$REPORT"
jq '.errors | group_by(.code) | map({code: .[0].code, count: length})' "$REPORT"
jq '.errors[] | {code, level, path, message}' "$REPORT"
```

## Understand the report

Each entry in `results` is a finding occurrence. `check_id` identifies the rule, `path` and `start.line` locate the match, and `extra` contains severity, message and available metadata such as CWE, OWASP, confidence, impact and likelihood. Metadata is rule-dependent and may be absent. Severity labels are scanner-native, not CVSS scores. `errors` records scan warnings and errors; `paths.scanned` lists scanned paths, not proof of complete parsing.

## Educational use case: potential path traversal

Suppose a rule identifies a request parameter used to construct a filesystem path. Review the input source, validation, normalization, directory containment checks and the final file operation. A match may be a genuine issue or a false positive if robust validation already exists. Prefer resolving paths against an approved directory and verifying containment; test the fix in an isolated environment. Re-run the scan and relevant application tests. Do not treat a disappeared finding alone as proof of remediation.

## Coverage and enforcement

Review parser warnings and excluded files. Framework-specific rules can match unrelated templates; validate the actual framework controls before suppressing a finding. Track justified exceptions with an owner and review date. Start with report-only scanning, then introduce reviewed rules or a baseline-based policy for new findings. `--error` can fail a scan on findings, but indiscriminate blocking may create noise. Add dedicated IaC and runtime testing to cover gaps.

## References

- [Semgrep CLI reference](https://semgrep.dev/docs/cli-reference)
- [GitHub CLI run commands](https://cli.github.com/manual/gh_run)
- [jq manual](https://jqlang.org/manual/)
