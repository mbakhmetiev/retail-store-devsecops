# Practical DevSecOps — Software Bill of Materials (SBOM)

Part of the [DevSecOps security engineering guides](README.md).

The implemented configuration is maintained in [`.github/actions/sbom/action.yml`](../../.github/actions/sbom/action.yml). The repository configuration is the source of truth.

## Purpose

An SBOM is a machine-readable inventory of software components, their versions, identifiers and, where discoverable, dependency relationships. Unlike a vulnerability report, it describes what software is present rather than only what known vulnerabilities affect it. An inventory can be reassessed when new vulnerability intelligence becomes available.

CycloneDX is an SBOM standard; Trivy is one tool capable of generating it. Other generators include Syft and ecosystem-specific build plugins.

## Scope and architecture

Generate an image SBOM after building and loading the final container image into Docker. This captures detected OS packages and application packages in the delivered artifact, including dependencies embedded in supported compiled binaries and archives. Source-level SBOMs complement image SBOMs by describing build-time and source dependencies that may not be present in the final image.

Run the generator in the same CI job as the build to avoid rebuilding or transferring images. Use a commit SHA tag for traceability and associate the SBOM with the immutable registry digest when publishing. A tag alone is not immutable.

## GitHub Actions implementation

The project implements `.github/actions/sbom/action.yml`:

```yaml
name: Software Bill of Materials
description: Generate CycloneDX SBOMs for locally built container images
inputs:
  images:
    description: Space-separated list of container image references
    required: true
runs:
  using: composite
  steps:
    - name: Generate container SBOMs
      shell: bash
      env:
        IMAGES: ${{ inputs.images }}
      run: |
        mkdir -p reports/sbom
        for image in $IMAGES; do
          echo "Generating SBOM for image: $image"
          docker image inspect "$image" --format 'Image ID: {{.Id}}'
          name=$(echo "$image" | tr '/:' '__')
          docker run --rm \
            -v /var/run/docker.sock:/var/run/docker.sock \
            -v trivy-cache:/root/.cache/trivy \
            -v "$PWD/reports/sbom:/reports" \
            aquasec/trivy:0.67.2 image \
            --image-src docker \
            --format cyclonedx \
            --output "/reports/${name}.cdx.json" \
            "$image"
          jq -e '.bomFormat == "CycloneDX"' \
            "reports/sbom/${name}.cdx.json" > /dev/null
        done
    - name: Upload SBOM reports
      if: always()
      uses: actions/upload-artifact@v4
      with:
        name: cyclonedx-sbom-reports
        path: reports/sbom/
        retention-days: 30
        if-no-files-found: error
```

Call the action after building images in a job that exposes a space-separated list of image references through a step named `containers`:

```yaml
- name: Generate SBOMs
  if: steps.containers.outputs.images != ''
  uses: ./.github/actions/sbom
  with:
    images: ${{ steps.containers.outputs.images }}
```

The caller must check out the repository, have Docker and jq available, and load the images into the local daemon. The example uses a pinned Trivy version for reproducibility, not a claim that it is the latest version. The Docker socket grants powerful access to the runner; use an isolated runner and trusted scanner images. The filename normalization is suitable for simple image references but may collide for arbitrary names. The format check is not full schema validation. An empty selection skips generation; ensure full validation selects all intended images. CycloneDX output from this command excludes vulnerability findings by default.

## Retrieve reports

```bash
gh run list --limit 5
gh run download <RUN_ID> --name cyclonedx-sbom-reports --dir /tmp/cyclonedx-sbom
ls -lh /tmp/cyclonedx-sbom/
```

## Understand CycloneDX JSON

- `bomFormat`, `specVersion`: document format and specification version.
- `metadata.component`: root subject of the inventory, such as a container image.
- `components`: discovered software component records.
- `purl`: standardized package URL, identifying ecosystem, package and version.
- `bom-ref`: document-local reference used to link components.
- `dependencies`: graph nodes (`ref`) and their outgoing dependency references (`dependsOn`).

## Analyze with jq

### Inventory overview

```bash
jq -s 'map({
  image: .metadata.component.name,
  version: .metadata.component.version,
  format: .bomFormat,
  spec_version: .specVersion,
  components: (.components // [] | length),
  dependency_nodes: (.dependencies // [] | length)
})' /tmp/cyclonedx-sbom/*.cdx.json
```

### Package ecosystems

```bash
jq '{image: .metadata.component.name, ecosystems: (
  [.components[]? | .purl // empty | split("/")[0] | sub("^pkg:"; "")]
  | group_by(.) | map({ecosystem: .[0], count: length})
)}' /tmp/cyclonedx-sbom/*.cdx.json
```

### Component types and package identifiers

```bash
jq '{image: .metadata.component.name, types: (
  [.components[]?] | group_by(.type) | map({type: .[0].type, count: length})
)}' /tmp/cyclonedx-sbom/*.cdx.json

jq '.components[]? | {name, version, purl}' /tmp/cyclonedx-sbom/*.cdx.json
```

### Dependency graph and identifier coverage

```bash
jq '{image: .metadata.component.name,
  dependency_nodes: (.dependencies // [] | length),
  dependency_edges: ([.dependencies[]? | .dependsOn[]?] | length),
  components_with_purl: ([.components[]? | select(.purl != null)] | length)
}' /tmp/cyclonedx-sbom/*.cdx.json
```

### Find a package across images

```bash
jq '.metadata.component.name as $image | .components[]?
  | select(.name == "spring-webmvc")
  | {image: $image, name, version, purl}' /tmp/cyclonedx-sbom/*.cdx.json
```

### Inspect root relationships and unresolved references

```bash
jq '.metadata.component["bom-ref"] as $root
  | .dependencies[]? | select(.ref == $root)' /tmp/cyclonedx-sbom/*.cdx.json

jq '([.metadata.component["bom-ref"], .components[]?["bom-ref"]]
  | map(select(. != null))) as $known
  | ([.dependencies[]? | .ref, .dependsOn[]?] | unique) - $known' \
  /tmp/cyclonedx-sbom/*.cdx.json
```

The second query is a diagnostic for simple, flat inventories, not a general CycloneDX validator: nested components, services and other reference types may require additional handling.

## Interpretation and limitations

Count component occurrences separately from unique packages. A dependency node is not necessarily a package, and a dependency edge is not a vulnerability. Missing PURLs may be legitimate for non-package components. A null root version may be acceptable if the image reference identifies the build. Missing application ecosystems can indicate scanner coverage limitations, not absence of dependencies. Use ecosystem-specific inventories where appropriate.

For production, validate against the matching CycloneDX schema, check expected inventory coverage, preserve image digest associations, and consider signing or attesting SBOMs. Store inventories with appropriate access controls and retention: they can reveal internal software composition. Reassess them against current vulnerability intelligence and correlate affected images with deployed workloads. An SBOM alone does not prove exploitability, provenance or absence of vulnerabilities.

## Project integration

This composite action is shared by [application CI](../../.github/workflows/pr.yaml) and the [artifact publishing workflow](../../.github/workflows/artifacts.yaml).

Pull requests select affected container projects. Manual application CI and release publication select all container projects. Release images are assessed before the same locally built images are published to ECR.
