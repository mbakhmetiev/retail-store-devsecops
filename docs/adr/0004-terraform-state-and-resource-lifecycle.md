# ADR-0004: Terraform State and Resource Lifecycle

## Status

Accepted

## Context

The project uses Terraform for bootstrap resources and eksctl with GitHub Actions for disposable application infrastructure.

Initially, the GitHub Actions OIDC provider and private Amazon ECR repositories were managed by a single Terraform root module and remote state. Although functional, this arrangement coupled resources with different lifecycles and increased the blast radius of destructive operations.

The GitHub OIDC provider is an account-level identity resource that may be shared by multiple projects. Container repositories and their stored images have an independent lifecycle, including storage cost and retention considerations. Application infrastructure must support frequent deployment and teardown without disrupting either capability.

## Decision

Separate Terraform root modules and remote states according to resource lifecycle and destruction blast radius.

| Root module                         | Responsibility                                                             | Lifecycle             |
| ----------------------------------- | -------------------------------------------------------------------------- | --------------------- |
| `terraform/bootstrap/identity`      | GitHub OIDC provider, publishing and infrastructure IAM roles and policies | Long-lived            |
| `terraform/bootstrap/registry`      | Private ECR repositories                                                   | Independently managed |
| Application infrastructure (eksctl) | VPC, EKS and associated application infrastructure                         | Disposable            |

Use a shared, versioned S3 backend bucket with independent state keys for each root module. Retain encryption and native S3 state locking.

Supply the bucket, region and state keys through environment variables and `terraform init -backend-config`. Backend configuration cannot reference ordinary Terraform input variables. Commit `.env.example` as the configuration template and keep `.env` outside version control.

Protect the shared OIDC provider with `prevent_destroy` while its resource declaration remains in the configuration. Keep ECR `force_delete` disabled to prevent accidental deletion of non-empty repositories.

Avoid using targeted destruction as a routine lifecycle management mechanism. Prefer explicit root module and state boundaries.

## Alternatives Considered

- **Single bootstrap state:** simpler initialization, but couples identity and registry lifecycle operations.
- **Targeted destruction:** allows selective operations but does not establish independent ownership or lifecycle boundaries.
- **Separate states:** introduces additional initialization and dependency management, but provides clearer ownership and smaller destruction blast radius.

## Consequences

- Registry resources can be managed independently without including the OIDC provider in their Terraform destruction plan.
- Disposable application infrastructure can be separated from persistent bootstrap resources.
- Each root module requires its own initialization, provider lock file and validation.
- Cross-state dependencies must be explicit. State separation does not eliminate runtime dependencies: deleting repositories or images can still disrupt publishing and deployment.
- State isolation is a lifecycle boundary, not an IAM access-control boundary. Backend permissions must be managed separately.
- The OIDC lifecycle safeguard does not prevent deletion outside Terraform or after removal of its resource declaration.

## Implementation and Validation

The existing OIDC provider and six ECR repositories were migrated using Terraform import followed by removal of their original state associations. State backups were retained, and the obsolete bootstrap root module was retired.

Both destination root modules returned zero-change plans after migration. The original state contained no managed resources before retirement. No AWS resources were recreated or deleted during the migration.

Bootstrap initialization and operational procedures are maintained in [the bootstrap runbook](../deployment/bootstrap.md).

## Subsequent decision: complete decommissioning

The original lifecycle safeguards described above have been
superseded by the requirement for complete project decommissioning.

The implemented ECR configuration uses `force_delete = true`.
The project-owned GitHub OIDC provider can also be destroyed
after verifying that no other IAM roles depend on it.

The bootstrap foundation remains persistent during routine
application environment destruction, but is not permanent.

Complete decommissioning follows this order:

1. Destroy the disposable application environment.
2. Destroy the Terraform registry resources.
3. Destroy the Terraform identity resources.
4. Verify that both Terraform states are empty.
5. Remove all state versions and delete markers.
6. Delete the dedicated S3 state bucket.

The existing Route 53 hosted zone and ACM certificate are
external prerequisites and remain outside project ownership.

Complete decommissioning has been validated. Reconstruction
after full decommissioning remains to be validated.

Deleting ECR repositories removes previously published releases
and rollback artifacts. The next deployment requires bootstrap
reconstruction and publication of a complete application release.

See the [bootstrap runbook](../deployment/bootstrap.md) and
[architecture acceptance report](../validation/e2e-acceptance.md).
