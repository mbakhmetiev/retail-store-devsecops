# Private ECR image publishing

## Purpose and scope

Publish security-assessed application images to private Amazon ECR for subsequent deployment to disposable EKS infrastructure. Publishing is manually triggered from `main`: the lab operator chooses which revisions to publish, avoiding unnecessary builds and registry growth on documentation-only commits. This is continuous delivery capability, not automatic deployment.

## Architecture

```mermaid
flowchart TD
    A[Manual dispatch on main] --> B[publish-build.yml]
    B --> C[artifacts.yaml]
    C --> D[Nx / Docker Buildx: linux/amd64]
    D --> E[Local Docker image store]
    E --> F[Trivy image scan]
    F --> G[CycloneDX SBOM]
    G --> H[AWS OIDC and private ECR login]
    H --> I[Docker tag and push]
    I --> J[Private ECR: immutable SHA tags]
```

The reusable workflow `.github/workflows/artifacts.yaml` is called by `.github/workflows/publish-build.yml`. Both restrict execution to `main`. Existing PR workflows remain responsible for application tests and source-level SAST, SCA, secrets and IaC assessments; publishing does not independently rerun those checks. Vulnerability findings are report-only, not a release approval or evidence of absence of vulnerabilities.

The current GitHub implementation uses Nx and Docker Buildx, not Kaniko. The same locally built image is scanned, inventoried, tagged and pushed without rebuilding between assessment and publication. Only Linux AMD64 is targeted initially.

## Prerequisites

- Complete [AWS bootstrap](bootstrap.md), including six private ECR repositories and the GitHub OIDC publishing role.
- Configure GitHub Actions variables `AWS_ACCOUNT_ID`, `AWS_REGION`, `AWS_ECR_ROLE_ARN`, `AWS_ECR_REGISTRY`.
- Authenticate GitHub CLI and AWS CLI locally for operational validation; install `jq`.
- Synchronize local `main` and load the project `.env` for AWS CLI commands.

The publishing role is restricted to the configured repository/branch subject and ECR publishing permissions. No static AWS credentials are required by the workflow. The job requests a 900-second AWS session and verifies the expected AWS account and registry. OIDC permission is job-scoped, but available throughout the build-and-publish job; late credential configuration does not isolate token access from earlier steps.

## Build and publication

Nx discovers all container targets, including the load generator. The workflow constructs a comma-separated project list and a space-separated image list using the full `GITHUB_SHA`.

```bash
yarn nx run-many \
  -t container \
  --projects="$PROJECTS" \
  --platforms=linux/amd64 \
  --load=true \
  --push=false \
  --tags="retail-store-sample-{projectName}:${GITHUB_SHA}" \
  --skip-nx-cache
```

The existing `.github/actions/container-scan` and `.github/actions/sbom` composite actions operate on the local images. After successful execution of those steps, AWS authentication and ECR login are performed. The publishing step verifies the registry and runs:

```bash
set -euo pipefail
[[ "$REGISTRY" == "$EXPECTED_REGISTRY" ]]
for image in $IMAGES; do
  docker tag "$image" "$REGISTRY/$image"
  docker push "$REGISTRY/$image"
done
```

Each of `cart`, `catalog`, `checkout`, `orders`, `ui`, and `load-generator` has its own `retail-store-sample-<component>` repository. The tag is the full source commit SHA, not `latest`. Docker push reports registry digests; the workflow does not yet generate a separate digest inventory artifact.

## Execute publishing

```bash
git switch main
git pull --ff-only origin main
gh workflow run publish-build.yml --ref main
gh run list --workflow publish-build.yml --limit 3
```

Select the intended run ID, then:

```bash
gh run watch <RUN_ID> --exit-status
gh run view <RUN_ID> --log
```

Check that build, scan, SBOM, OIDC, ECR login and publication steps all succeed. Retrieve reports with `gh run download <RUN_ID> --dir reports/<RUN_ID>` (substitute the actual ID). Reports describe the images assessed in that run; do not assume reports from a later rebuild describe an earlier published artifact.

## Independently validate the registry

Use the run's actual commit SHA, not necessarily the current local HEAD:

```bash
source .env
RUN_ID=47297758385 # replace for subsequent runs
IMAGE_TAG=$(gh run view "$RUN_ID" --json headSha --jq .headSha)
(
  set -euo pipefail
  for component in $(jq -r '.[]' <<< "$TF_VAR_ecr_repository_names"); do
    repository="${TF_VAR_ecr_repository_prefix}-${component}"
    echo "=== $repository ==="
    aws ecr describe-images \
      --region "$AWS_REGION" \
      --repository-name "$repository" \
      --image-ids imageTag="$IMAGE_TAG" \
      --query 'imageDetails[].{Tags:imageTags,Digest:imageDigest,ManifestType:imageManifestMediaType,Size:imageSizeInBytes}' \
      --output table
  done
)
```

Verify all six repositories contain the expected tag and record the registry digest when selecting an application revision for deployment. These administrative CLI checks use the operator's AWS identity, not the publishing role.

## OCI indexes and attestations

A single-platform Buildx build can produce an OCI image index containing both a runnable platform manifest and an attestation manifest. ECR may display three entries: a tagged index, an untagged application manifest and an untagged attestation manifest. The latter is not a second runnable image. Do not delete referenced untagged manifests simply because they have no tags.

```bash
aws ecr batch-get-image \
  --region "$AWS_REGION" \
  --repository-name retail-store-sample-cart \
  --image-ids imageTag="$IMAGE_TAG" \
  --query 'images[0].imageManifest' \
  --output text | jq .
```

The validated cart index contains a `linux/amd64` descriptor and an `unknown/unknown` descriptor annotated `vnd.docker.reference.type: attestation-manifest`. Its `vnd.docker.reference.digest` matches the runnable image digest. The attestation payload, signature and authenticity have not been independently verified. The index digest differs from the platform manifest digest and the local Docker image ID. Kubernetes can resolve the tagged index to the compatible platform image; digest-pinned deployment can use the index digest.

## Immutable tags and recovery

ECR repositories use `image_tag_mutability = "IMMUTABLE"`. An existing tag cannot be reassigned to a different manifest. This protects the source revision-to-artifact association against accidental overwrites. Authorized deletion and subsequent tag reuse remain possible; immutability is not a deletion protection mechanism.

A rebuild of the same Git commit is not necessarily reproducible: base images, package downloads, timestamps and provenance metadata can change the manifest digest. A rerun may therefore fail with an immutable tag conflict. An identical manifest may be treated as already present; do not depend on this for recovery.

Publication is sequential, not transactional. If three images are pushed and the fourth fails, the first three remain in ECR. A rerun of the same commit may stop at the first existing tag because the script uses `set -e`. There is no automatic rollback or resume mechanism.

**We have deliberately chosen safety and simplicity over automated recovery.** This is an intentional engineering decision for our manually operated disposable lab.

When publication fails:

1. Inspect the failed workflow log and determine the failure cause.
2. Query each repository for the run's commit tag and record existing digests. Distinguish missing tags from authorization or connectivity errors.
3. Preserve existing published artifacts and their original reports. Do not automatically delete or overwrite them.
4. Prefer publishing a new, intentional source revision after correcting the failure, then validate the complete six-image set. If recovering the original revision is necessary, explicitly assess and publish only missing artifacts, retaining the corresponding reports and documenting the mixed build history. The current workflow does not provide a selective resume mode.
5. Do not deploy an incomplete release set.

Skipping existing tags automatically is not sufficient to guarantee that newly generated scan reports correspond to those existing artifacts. Digest-aware resume, unique build identifiers and reproducible builds are possible future improvements, not current requirements. The publishing role is not granted image deletion permissions.

## Validation evidence

The first successful manual publication was GitHub Actions run [47297758385](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47297758385), on 4 December 2026. The build-and-publish job completed in 4m 49s. All six repositories were independently verified through `describe-images` with commit tag `65ad6e73fc91d0425364bb8e7d3a5a9eaae396fe` and OCI index media type.

| Component      | Published OCI index digest                                                |
| -------------- | ------------------------------------------------------------------------- |
| cart           | `sha256:d516d4b69f6aad43a5e63cd69b10af80485ccf29bc18ca32e0fd9e3b1450897a` |
| catalog        | `sha256:ed181deb4935a6f1d84d3433234b7defdcd37be1eef54388624b1b73b8ec2f7a` |
| checkout       | `sha256:7fdc570bca643d9af6546aadb27ada58be525d149d24b5406993601370b2ae12` |
| orders         | `sha256:50f9d347a9fd9840ce95fbaaec22e9b33638d5ec6168c2c09eeabf945378af05` |
| ui             | `sha256:88573052a9141440c7887caa50500fadf28a7ca6b7562310613988bcf96774a0` |
| load-generator | `sha256:ec35df9e5897d3e378cf1ef2e24523a8a8868530b84523634aeec5f74665baa6` |

The cart platform and attestation descriptors were inspected independently. Other platform manifests, attestation authenticity, actual Kubernetes pulls, rerun recovery and negative OIDC tests remain unverified. Node.js 20 action deprecation warnings were non-blocking. Successful scans do not imply vulnerability-free images.

## Next milestone

Keep ECR and identity resources persistent and provision disposable infrastructure with Terraform: VPC, EKS, Argo CD and application deployment. Image publishing remains manual; application deployment and teardown are separate operations.
