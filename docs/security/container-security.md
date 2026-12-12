# Practical DevSecOps: Container Image Security with Trivy

Part of the [DevSecOps security engineering guides](README.md).

The implemented configuration is maintained in [`.github/actions/container-scan/action.yml`](../../.github/actions/container-scan/action.yml). The repository configuration is the source of truth.

## Purpose and scope

Container image scanning identifies known vulnerabilities in operating-system packages and detectable application dependencies in the built artifact. It complements source-level SCA, which examines manifests and lockfiles. It does not establish exploitability, runtime exposure or absence of vulnerabilities.

## CI architecture

Build and scan images in the same job so they share the local Docker daemon. Explicitly load images, disable publishing during PR validation, and bypass task-result caching if it does not restore images. Docker layer caching can remain enabled. Tag images with the full commit SHA and verify the image exists before scanning. A SHA tag is not an immutable digest.

## Reusable GitHub Actions composite action

The project implements `.github/actions/container-scan/action.yml`:

```yaml
name: Container Image Security
description: Scan locally built container images using Trivy
inputs:
  images:
    description: Space-separated list of container image references
    required: true
runs:
  using: composite
  steps:
    - name: Scan container images
      shell: bash
      env:
        IMAGES: ${{ inputs.images }}
      run: |
        mkdir -p reports/container
        for image in $IMAGES; do
          docker image inspect "$image" --format 'Image ID: {{.Id}}'
          name=$(echo "$image" | tr '/:' '__')
          docker run --rm \
            -v /var/run/docker.sock:/var/run/docker.sock \
            -v trivy-cache:/root/.cache/trivy \
            -v "$PWD/reports/container:/reports" \
            aquasec/trivy:0.67.2 image \
            --image-src docker --scanners vuln --exit-code 0 \
            --format json --output "/reports/${name}.json" "$image"
          docker run --rm \
            -v "$PWD/reports/container:/reports" \
            aquasec/trivy:0.67.2 convert --format sarif \
            --output "/reports/${name}.sarif" "/reports/${name}.json"
        done
    - name: Upload container security reports
      if: always()
      uses: actions/upload-artifact@v4
      with:
        name: trivy-container-reports
        path: reports/container/
        retention-days: 30
        if-no-files-found: error
```

Call after the image build step in the same job:

```yaml
- name: Container image security
  uses: ./.github/actions/container-scan
  with:
    images: ${{ steps.containers.outputs.images }}
```

The preceding selection step must provide a nonempty list of locally built image references. Skip scanning when no images are selected. Docker socket access is privileged; use trusted runners and scanner images. The pinned scanner version is illustrative, not a claim that it is the latest. Maintain scanner versions and vulnerability databases.

## Retrieve reports

```bash
gh run list --limit 10
gh run watch RUN_ID --exit-status
gh run download RUN_ID --name trivy-container-reports --dir /tmp/trivy-container
ls -lh /tmp/trivy-container/
```

Expect one JSON and one SARIF file per scanned image. JSON supports detailed analysis; SARIF supports compatible security tooling. Uploading SARIF as an artifact does not automatically populate GitHub code scanning.

## Analyze reports with jq

Counts by image and severity:

```bash
jq -s 'map({image: .ArtifactName, total: ([.Results[]?.Vulnerabilities[]?] | length), severity: ([.Results[]?.Vulnerabilities[]?] | group_by(.Severity) | map({key: .[0].Severity, value: length}) | from_entries)})' /tmp/trivy-container/*.json
```

Inspect OS and application coverage:

```bash
jq '{image: .ArtifactName, os: .Metadata.OS, targets: [.Results[]? | {target: .Target, class: .Class, type: .Type, vulnerabilities: (.Vulnerabilities // [] | length)}]}' /tmp/trivy-container/*.json
```

Critical findings and reported fixes:

```bash
jq '.ArtifactName as $image | .Results[]?.Vulnerabilities[]? | select(.Severity == "CRITICAL") | {image: $image, cve: .VulnerabilityID, package: .PkgName, installed: .InstalledVersion, fixed: .FixedVersion}' /tmp/trivy-container/*.json
```

Distinct vulnerability identifiers across images:

```bash
jq -s '[.[] | .Results[]?.Vulnerabilities[]? | .VulnerabilityID] | unique | length' /tmp/trivy-container/*.json
```

## Interpret findings

`os-pkgs` denotes operating-system packages; `lang-pkgs` denotes detected language packages. Targets can include Java archives, compiled Go binaries and Node.js dependencies. Inspect target coverage before interpreting zero findings. A missing application target is not evidence that application dependencies are safe. Counts across images represent occurrences, not necessarily unique CVEs. Validate reported fixes against vendor advisories and assess reachability, exposure and compatibility before remediation.

## Reporting versus enforcement

`--exit-code 0` allows vulnerability findings without failing CI. Operational failures should still fail the scan step. Introduce enforcement after establishing a baseline and an exception policy. Publish the exact scanned artifact, record its registry digest, and rescan as vulnerability intelligence changes. Runtime assessment and SBOM generation are complementary capabilities.

## References

- [Trivy documentation](https://trivy.dev/)
- [GitHub Actions composite actions](https://docs.github.com/en/actions/sharing-automations/creating-actions/creating-a-composite-action)

## Project integration

This composite action is shared by [application CI](../../.github/workflows/pr.yaml) and the [artifact publishing workflow](../../.github/workflows/artifacts.yaml).

Pull requests select affected container projects. Manual application CI and release publication select all container projects. Release images are assessed before the same locally built images are published to ECR.
