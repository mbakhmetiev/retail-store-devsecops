# Amazon EKS Provisioning

## Architecture

The disposable environment uses standard Amazon EKS with managed EC2 node groups. GitHub Actions orchestrates provisioning and destruction using eksctl and AWS CloudFormation. Argo CD will manage application deployment from Git using images published to private Amazon ECR; this application layer is not yet implemented.

Terraform remains responsible for the persistent bootstrap infrastructure. The existing ACM wildcard certificate and Route 53 hosted zone are reused and must survive environment destruction. No additional Terraform state is required for EKS.

Local execution is limited to configuration development, validation and troubleshooting. Cluster creation and destruction are performed through GitHub Actions.

## Prerequisites

- AWS CLI and authorized AWS credentials for read-only local checks.
- mise-managed eksctl (0.232.0) and kubectl (1.36; tested with 1.36.7).
- GNU envsubst, provided by `gettext-base` on Debian.
- A local `.env` populated using `.env.example`.

```bash
mise install
mise exec -- eksctl version
mise exec -- kubectl version --client
command -v envsubst
```

If envsubst is missing on Debian:

```bash
sudo apt install gettext-base
```

## Cluster configuration

The version-controlled template is `deploy/eks/cluster.yaml.tpl`. Environment-specific values are externalized in `.env` and `.env.example`. The local `.env` is not committed. GitHub Actions supplies equivalent environment variables during deployment.

| Parameter                         | Initial configuration  |
| --------------------------------- | ---------------------- |
| Cluster                           | retail-store-devsecops |
| Region                            | us-east-1              |
| Kubernetes                        | 1.36                   |
| EKS mode                          | Standard               |
| VPC CIDR                          | 10.0.0.0/16            |
| Availability zones                | us-east-1a, us-east-1b |
| NAT gateway                       | Single                 |
| Managed node group                | workers                |
| Instance type                     | t3.medium (AMD64)      |
| Desired / minimum / maximum nodes | 3 / 1 / 4              |
| Node operating system             | Amazon Linux 2023      |
| Node storage                      | 30 GiB encrypted gp3   |

A single NAT gateway reduces lab costs but introduces an availability trade-off. Node group capacity limits do not themselves enable workload-driven autoscaling.

## Security decisions

### EKS access entries

```yaml
accessConfig:
  authenticationMode: API
```

Use EKS access entries rather than the legacy aws-auth ConfigMap. This provides an API-based mechanism for managing IAM principal access to Kubernetes. The deployment identity and its Kubernetes authorization must be explicitly reviewed during provisioning.

### EC2 instance metadata protection

```yaml
managedNodeGroups:
  - name: workers
    disableIMDSv1: true
    disablePodIMDS: true
```

Restrict ordinary pods from accessing EC2 instance metadata. Application workloads should not inherit the AWS permissions of the worker node IAM role. Workloads requiring AWS access should use dedicated identities, such as IAM roles for service accounts (IRSA).

The configuration requires IMDSv2 and restricts pod metadata access. These settings are defense in depth, not a complete isolation boundary for privileged or host-networked workloads. Validate actual enforcement after provisioning.

### Additional controls

Worker nodes use private subnets, encrypted EBS volumes and disabled SSH access. The EKS IAM OIDC provider is enabled for IRSA; it is distinct from the persistent GitHub Actions OIDC provider. Optional node-role add-on policies are not enabled in the current configuration.

Both public and private EKS API endpoints are currently enabled. For the initial lab, the public API endpoint is reachable without source CIDR restriction so GitHub-hosted runners can connect. IAM authentication and Kubernetes authorization still apply. Private-only runner connectivity (including a possible SSM-based approach) and CIDR hardening are deferred. Control plane CloudWatch logging is currently disabled.

## Render and validate locally

Check the available standard-support Kubernetes versions:

```bash
source .env
aws eks describe-cluster-versions \
  --region "$AWS_REGION" \
  --query 'clusterVersions[?versionStatus==`STANDARD_SUPPORT`].{Version:clusterVersion,Default:defaultVersion,EndOfSupport:endOfStandardSupportDate}' \
  --output table
```

Render the template for inspection:

```bash
source .env
envsubst < deploy/eks/cluster.yaml.tpl
```

Check that every referenced variable is set and nonempty before rendering (Bash):

```bash
(
  set -euo pipefail
  source .env
  for var in $(envsubst --variables "$(cat deploy/eks/cluster.yaml.tpl)" | sort -u); do
    if [[ -z "${!var:-}" ]]; then
      printf 'Missing required variable: %s\n' "$var" >&2
      exit 1
    fi
  done
  envsubst < deploy/eks/cluster.yaml.tpl |
    eksctl create cluster -f - --dry-run
)
```

The variable check is important because envsubst silently replaces unset variables with empty strings. The rendered configuration does not need to be committed.

Inspect the effective dry-run output for:

- `accessConfig.authenticationMode: API`
- `autoModeConfig.enabled: false`
- `iam.withOIDC: true`
- `managedNodeGroups[].disableIMDSv1: true`
- `managedNodeGroups[].disablePodIMDS: true`
- `managedNodeGroups[].privateNetworking: true`
- `managedNodeGroups[].volumeEncrypted: true`
- `managedNodeGroups[].ssh.allow: false`
- Expected cluster name, region, Kubernetes version, availability zones and node capacity.

The template rendering and eksctl dry-run have succeeded with the intended configuration. Dry-run validates configuration parsing and defaults; it does not prove AWS provisioning permissions, capacity availability, runtime security enforcement or successful teardown.

## GitHub Actions Configuration

GitHub Actions configuration is centralized in `scripts/configure-github.sh`.

The script combines deployment parameters defined in `.env` with persistent AWS resource identifiers retrieved from Terraform outputs.

It is responsible for:

- Synchronizing AWS, ECR, EKS, DNS and ACM repository variables.
- Creating and configuring the infrastructure deployment environment.
- Restricting infrastructure deployments to the `main` branch.
- Verifying that no additional deployment branch or tag policies are authorized.

### Configuration and validation

Load the environment configuration and validate the script:

```bash
source .env
bash -n scripts/configure-github.sh
./scripts/configure-github.sh
```

Inspect the configured repository variables:

```bash
gh variable list --repo "$GITHUB_REPOSITORY"
```

Verify the deployment environment:

```bash
gh api \
  "repos/${GITHUB_REPOSITORY}/environments/${INFRA_DEPLOYMENT_ENVIRONMENT}" \
  --jq '{name, protection_rules, deployment_branch_policy}'
```

Verify the authorized deployment branches:

```bash
gh api \
  "repos/${GITHUB_REPOSITORY}/environments/${INFRA_DEPLOYMENT_ENVIRONMENT}/deployment-branch-policies" \
  --jq '.branch_policies[] | {name, type}'
```

The only authorized deployment policy must be the `main` branch.

### Security considerations

Infrastructure deployment workflows use a dedicated GitHub environment named `infrastructure`.

Unlike the ECR publishing role, the infrastructure deployment role uses an environment-specific OIDC trust condition. Both roles share the persistent GitHub OIDC provider and are managed by `terraform/bootstrap/identity`. See [AWS bootstrap](bootstrap.md) for the trust policy and Terraform procedure.

Because an environment-specific OIDC subject does not identify the originating branch, the GitHub environment deployment branch policy provides an essential additional security control.

The configuration script verifies that only the `main` branch is authorized. Unexpected branch or tag policies cause the script to terminate with an error rather than automatically deleting existing policies.

Required reviewer approval is not currently configured.

### Infrastructure federation validation

The `AWS_INFRA_ROLE_ARN` repository variable is retrieved from the Terraform output `github_infra_deploy_role_arn`. It is not a static credential.

The existing `validate-aws-oidc.yml` workflow uses a matrix to validate both IAM roles independently. The infrastructure job runs in the configured deployment environment; ECR authentication is performed only by the ECR job.

```bash
gh workflow run validate-aws-oidc.yml --repo "$GITHUB_REPOSITORY" --ref main
gh run list --repo "$GITHUB_REPOSITORY" --workflow validate-aws-oidc.yml --limit 3
```

[Run 47359163200](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47359163200) confirmed successful STS federation for both roles and ECR authentication on 2026-12-04. At the time of that federation test the infrastructure role had no attached permissions policies; the provisioning policy described below has since been applied. Negative authorization tests have not been performed.

### Repeatability

The configuration script can be executed repeatedly. Existing repository variables are updated, and the deployment branch policy is not duplicated.

Repeatability has been successfully validated through consecutive executions.

GitHub configuration variables must not use the reserved `GITHUB_` prefix. The deployment environment name is therefore exposed through `INFRA_DEPLOYMENT_ENVIRONMENT`.

## Infrastructure IAM permissions

The persistent role `retail-store-github-infra-deploy` is managed by Terraform in `terraform/bootstrap/identity`. Its inline policy `eks-infrastructure-management` is rendered from `policies/eks-deploy.json.tftpl`. The cluster name is passed to Terraform through `TF_VAR_eks_cluster_name` to scope eksctl-generated resource names, not to provision EKS with Terraform.

| Permission group                | Scope and purpose                                                                           |
| ------------------------------- | ------------------------------------------------------------------------------------------- |
| EC2, EKS, Auto Scaling          | Broad service permissions restricted to the configured AWS region                           |
| CloudFormation stack management | Stacks matching `eksctl-retail-store-devsecops-*`, including termination protection updates |
| CloudFormation discovery        | Regional stack listing and template validation                                              |
| SSM parameter discovery         | AWS public service parameters for optimized AMIs                                            |
| IAM role management             | eksctl-generated role name prefix                                                           |
| Managed policy attachment       | eksctl role prefix and explicit AWS managed policy ARN allowlist                            |
| PassRole                        | eksctl role prefix; EKS and EC2 service conditions                                          |
| IAM identity discovery          | Account IAM users and roles                                                                 |
| EKS OIDC provider management    | Regional EKS issuer ARN pattern; provider listing separately allowed                        |
| Service-linked role creation    | EKS, EKS node groups and Auto Scaling services                                              |

This is a functional lab baseline, not a fully least-privilege policy. In particular, regional EC2, EKS and Auto Scaling permissions are broad. Future components may require additional scoped permissions. Do not grant speculative permissions in advance.

Apply persistent IAM changes separately from the disposable lifecycle:

```bash
source .env
terraform -chdir=terraform/bootstrap/identity plan
terraform -chdir=terraform/bootstrap/identity apply
terraform -chdir=terraform/bootstrap/identity plan
```

Review the plan before applying. The final plan should report no changes. See [AWS bootstrap](bootstrap.md) for backend initialization.

## Deployment and destruction workflows

Both workflows are manually dispatched from `main`, use the `infrastructure` GitHub environment, request temporary AWS credentials through OIDC and share the `disposable-infrastructure` concurrency group with `cancel-in-progress: false`. This prevents simultaneous running lifecycle jobs; it is not a guaranteed FIFO queue for pending runs. Both jobs have a 60-minute timeout.

### Provisioning

Workflow: `.github/workflows/deploy-environment.yml`.

1. Check out the repository and initialize mise without installing the full application toolchain.
2. Install eksctl and kubectl; print tool versions.
3. Assume the infrastructure IAM role using `aws-actions/configure-aws-credentials@v6.3.1`, checking the expected AWS account. Session name: `github-eks-deploy`; duration: 3600 seconds.
4. Populate environment variables from repository configuration, check all template variables, and render `deploy/eks/cluster.yaml.tpl` into `$RUNNER_TEMP/cluster.yaml`.
5. Validate with `eksctl create cluster -f "$RUNNER_TEMP/cluster.yaml" --dry-run`.
6. Provision using `eksctl create cluster -f "$RUNNER_TEMP/cluster.yaml"`.
7. Verify cluster status, update kubeconfig and list nodes and pods using the same assumed role.

```bash
source .env
gh workflow run deploy-environment.yml --ref main --repo "$GITHUB_REPOSITORY"
gh run list --workflow deploy-environment.yml --limit 1 --repo "$GITHUB_REPOSITORY"
gh run watch --repo "$GITHUB_REPOSITORY" --exit-status
```

Select the deployment run when prompted. Interrupting the local watch with Ctrl+C does not cancel the remote workflow. Avoid cancelling provisioning itself because AWS resources may remain partially created.

### Observed provisioning sequence

Successful [run 47398940784](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47398940784), 2026-12-04, took **23m 08s** overall. The eksctl creation phase took approximately **22m 46s**. Times below are UTC and represent observed log milestones, not exact AWS resource completion timestamps.

| Time              | Observed event                                              |
| ----------------- | ----------------------------------------------------------- |
| 18:33:26–27       | eksctl starts and submits the cluster CloudFormation stack  |
| 18:50:29          | Cluster stack wait ends; initial add-on creation begins     |
| 18:50:30–31       | VPC CNI, kube-proxy and CoreDNS creation accepted           |
| 18:52:32          | VPC CNI reported active                                     |
| 18:52:33–18:53:13 | VPC CNI IAM stack deployed and add-on updated; active again |
| 18:53:14          | Managed node group stack submitted                          |
| 18:56:10          | Cluster resources created; all three worker nodes ready     |
| 18:56:11          | Metrics Server add-on creation accepted                     |
| 18:56:12          | eksctl reports cluster ready                                |
| 18:56:13–15       | AWS and Kubernetes verification succeeds                    |

The control plane and networking stack took approximately 17 minutes, the largest portion of the deployment. The managed node group stack took approximately three minutes. The initial VPC CNI warning about OIDC not yet being enabled occurred before the subsequent OIDC/IRSA configuration stage; the add-on was later reported active. Independently verifying the actual OIDC provider and CNI role association remains useful.

The cluster stack provisions the VPC, two public and two private subnets, internet gateway, single NAT gateway and Elastic IP, routing, security groups, cluster IAM role and EKS control plane. Separate stacks manage the VPC CNI IAM role and managed node group.

| Availability zone | Public subnet | Private subnet |
| ----------------- | ------------- | -------------- |
| us-east-1a        | 10.0.0.0/19   | 10.0.64.0/19   |
| us-east-1b        | 10.0.32.0/19  | 10.0.96.0/19   |

### Infrastructure verification

The workflow executes:

```bash
aws eks describe-cluster --name "$EKS_CLUSTER_NAME" \
  --query 'cluster.{Name:name,Status:status,Version:version}'
aws eks update-kubeconfig --name "$EKS_CLUSTER_NAME" --region "$AWS_REGION"
kubectl get nodes -o wide
kubectl get pods -A
```

These Kubernetes commands run on the GitHub-hosted runner under the infrastructure role, not the local IAM user.

| Check                    | Observed result                               |
| ------------------------ | --------------------------------------------- |
| Cluster status           | ACTIVE, Kubernetes 1.36                       |
| Worker nodes             | 3/3 Ready, no public IP addresses             |
| Node version             | v1.36.5-eks-9adbfea                           |
| Node OS and architecture | Amazon Linux 2023, AMD64                      |
| Container runtime        | containerd 2.3.7                              |
| VPC CNI                  | 3 pods, all containers ready                  |
| CoreDNS                  | 2 pods, all containers ready                  |
| kube-proxy               | 3 pods, all containers ready                  |
| Container restarts       | Zero across the eight observed pods           |
| Metrics Server           | Creation accepted; pod readiness not verified |
| Application workloads    | Not deployed                                  |

The workflow lists nodes and pods but does not yet enforce the expected node count or pod readiness as automated assertions. The results above were reviewed from the run logs.

### Kubernetes authorization

AWS IAM infrastructure permissions and Kubernetes authorization are separate layers. With API authentication, EKS access entries authorize IAM principals without the legacy `aws-auth` ConfigMap.

Observed access entries include the EKS service-linked role, the managed node group IAM role and the GitHub Actions infrastructure role. The infrastructure role has the automatically associated `AmazonEKSClusterAdminPolicy` at cluster scope, verified after successful provisioning:

```bash
INFRA_ROLE_ARN=$(gh variable get AWS_INFRA_ROLE_ARN --repo "$GITHUB_REPOSITORY")
aws eks list-access-entries --cluster-name "$EKS_CLUSTER_NAME"
aws eks list-associated-access-policies \
  --cluster-name "$EKS_CLUSTER_NAME" --principal-arn "$INFRA_ROLE_ARN"
```

This grants full Kubernetes administration, sufficient for future Helm and Argo CD installations at the Kubernetes authorization layer. Additional AWS-side permissions may be required. Personal IAM user access is intentionally deferred; the AWS console may display `Unauthorized` for Kubernetes resources even while the automated workflow succeeds. Do not create manual access entries as part of this milestone.

### Destruction

Workflow: `.github/workflows/destroy-environment.yml`.

The workflow installs eksctl, assumes the same infrastructure role (session `github-eks-destroy`, 3600 seconds), validates required configuration and executes:

```bash
eksctl delete cluster --name "$EKS_CLUSTER_NAME" --region "$AWS_REGION" --wait
```

It then checks that no CloudFormation stacks with the cluster prefix remain in a status other than `DELETE_COMPLETE`.

```bash
gh workflow run destroy-environment.yml --ref main --repo "$GITHUB_REPOSITORY"
gh run watch --repo "$GITHUB_REPOSITORY" --exit-status
```

Before destruction, capture the VPC ID and relevant resource IDs for post-destruction checks:

```bash
VPC_ID=$(aws eks describe-cluster --name "$EKS_CLUSTER_NAME" \
  --query 'cluster.resourcesVpcConfig.vpcId' --output text)
aws ec2 describe-instances --filters "Name=vpc-id,Values=$VPC_ID" \
  --query 'Reservations[].Instances[].{ID:InstanceId,State:State.Name,Volumes:BlockDeviceMappings[].Ebs.VolumeId}'
aws ec2 describe-nat-gateways --filter "Name=vpc-id,Values=$VPC_ID" \
  --query 'NatGateways[].{ID:NatGatewayId,Addresses:NatGatewayAddresses}'
```

After destruction, verify EKS absence (expect `ResourceNotFoundException`, not an authorization error), no active CloudFormation stacks, no VPC, and no remaining live NAT gateway:

```bash
aws eks describe-cluster --name "$EKS_CLUSTER_NAME"
aws cloudformation list-stacks \
  --query "StackSummaries[?starts_with(StackName, 'eksctl-${EKS_CLUSTER_NAME}-') && StackStatus!='DELETE_COMPLETE'].[StackName,StackStatus]" \
  --output table
aws ec2 describe-vpcs --filters "Name=vpc-id,Values=$VPC_ID" --query 'Vpcs'
aws ec2 describe-nat-gateways --filter "Name=vpc-id,Values=$VPC_ID" \
  --query 'NatGateways[].{ID:NatGatewayId,State:State}'
aws ec2 describe-instances --filters "Name=vpc-id,Values=$VPC_ID" \
  --query 'Reservations[].Instances[].{ID:InstanceId,State:State.Name}'
aws ec2 describe-volumes --filters "Name=tag:Project,Values=$PROJECT_NAME"
aws ec2 describe-addresses --filters "Name=tag:Project,Values=$PROJECT_NAME"
aws iam list-roles --query "Roles[?starts_with(RoleName, 'eksctl-${EKS_CLUSTER_NAME}-')].RoleName"
```

Deleted NAT gateways and terminated instances may remain visible temporarily. Tag-based checks do not exclude untagged orphans: also check captured EBS volume IDs and Elastic IP allocation IDs directly. If destruction has already started, recover the original resource IDs from historical CloudFormation stack resources using the full stack ID. Verify removal of the cluster-specific IAM OIDC provider while retaining the GitHub OIDC provider.

Verify persistent bootstrap resources remain intact:

```bash
terraform -chdir=terraform/bootstrap/identity plan
terraform -chdir=terraform/bootstrap/registry plan
```

Both plans should report no changes. Preserve the S3 state bucket, six ECR repositories and their images, GitHub OIDC provider and roles, existing ACM certificate and Route 53 hosted zone. Verify the certificate and hosted zone separately when relevant.

When application ingress and persistent volumes are introduced, remove application resources and DNS aliases while their controllers are still operational, verify load balancer and storage cleanup, then destroy EKS. This extended teardown sequence is not implemented yet.

## Troubleshooting and lessons learned

### Missing managed policy attachment permission

Initial deployment [run 47369727978](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47369727978) failed after 17m 40s. The cluster and VPC CNI stacks were `CREATE_COMPLETE`; the managed node group stack rolled back. CloudFormation reported `iam:AttachRolePolicy` denied for `NodeInstanceRole`.

The generated node group template required `AmazonEC2ContainerRegistryPullOnly`, `AmazonEKSWorkerNodePolicy` and `AmazonSSMManagedInstanceCore`. The last policy was absent from the infrastructure role's managed-policy allowlist. Inspect the generated template rather than broadening IAM indiscriminately:

```bash
aws cloudformation get-template \
  --stack-name "eksctl-${EKS_CLUSTER_NAME}-nodegroup-workers" \
  --output json --no-cli-pager > /tmp/nodegroup-template.json
jq '.TemplateBody.Resources.NodeInstanceRole.Properties.ManagedPolicyArns' /tmp/nodegroup-template.json
```

The JSON output preserved the template object; the earlier text-output approach failed. The correction added `AmazonSSMManagedInstanceCore` to the `EksManagedPolicyAttachment` statement's `iam:PolicyARN` allowlist, retaining the existing role prefix restriction. This does not grant GitHub Actions permission to initiate SSM sessions.

### Missing CloudFormation termination protection permission

Initial destruction [run 47377906103](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47377906103) failed before deleting the node group stack because eksctl attempted `cloudformation:UpdateTerminationProtection`. The correction added this action to `CloudFormationStackManagement`, retaining the existing stack ARN scope.

Both corrections were applied through the persistent Terraform identity root and committed to the repository. No manual changes to the disposable cluster were needed.

### Inspect failed or running workflows

```bash
gh run list --workflow deploy-environment.yml --limit 1 --repo "$GITHUB_REPOSITORY"
gh run view <RUN_ID> --log-failed --repo "$GITHUB_REPOSITORY"
aws cloudformation describe-stack-events \
  --stack-name "eksctl-${EKS_CLUSTER_NAME}-nodegroup-workers" \
  --query "StackEvents[?ResourceStatus=='CREATE_FAILED'].[Timestamp,LogicalResourceId,ResourceStatusReason]" \
  --output table
```

For running workflows, use `gh run watch` for step progress or `gh run view <RUN_ID> --web` for live logs. For deleted stacks, use the historical full stack ID rather than the stack name. Use explicit `--repo "$GITHUB_REPOSITORY"` for GitHub CLI commands: repository variable lookup unexpectedly targeted the upstream repository even after setting the default repository. The underlying CLI behavior remains unconfirmed.

## Lifecycle validation status

| Operation                                | Run                                                                                           | Result                                    | Duration                     |
| ---------------------------------------- | --------------------------------------------------------------------------------------------- | ----------------------------------------- | ---------------------------- |
| Initial deployment                       | 47369727978                                                                                   | Failed: managed policy attachment         | 17m 40s                      |
| Initial destruction                      | 47377906103                                                                                   | Failed: termination protection permission | Failed before stack deletion |
| Recovery destruction                     | [47397014785](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47397014785) | Successful                                | 5m 49s                       |
| Second deployment                        | [47398940784](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47398940784) | Successful                                | 23m 08s                      |
| Destruction of fully operational cluster | [47405069686](https://github.com/mbakhmetiev/retail-store-devsecops/actions/runs/47405069686) | Successful                                | 14m 49s                      |

Recovery destruction was verified: all three CloudFormation stacks reached `DELETE_COMPLETE`, the EKS cluster and VPC disappeared, the NAT gateway was deleted, and no project-tagged EBS volumes, Elastic IPs or matching eksctl IAM roles remained. The failed deployment had not created a working node group, so this does not establish cleanup of a fully operational cluster. CloudFormation `DeletionTime` records deletion initiation, not completion.

### Full environment destruction validation

On 2026-12-04, the destruction workflow completed successfully in 14m 49s after the successful 23m 08s provisioning run. Combined workflow execution time was 37m 57s, excluding the interval between runs.

| Post-destruction check                                                           | Observed result                              |
| -------------------------------------------------------------------------------- | -------------------------------------------- |
| EKS cluster list in us-east-1                                                    | Empty                                        |
| CloudFormation stacks with the project cluster prefix, excluding DELETE_COMPLETE | None                                         |
| Project-tagged EC2 instances in pending, running, stopping or stopped states     | None                                         |
| Project-tagged EBS volumes                                                       | None                                         |
| Project-tagged VPCs                                                              | None                                         |
| Terraform identity plan                                                          | No changes; state lock acquired and released |
| Terraform registry plan                                                          | No changes; state lock acquired and released |

The identity refresh confirmed the persistent GitHub OIDC provider, both GitHub IAM roles and their inline policies. The registry refresh confirmed all six private ECR repositories. Both Terraform roots matched their configuration after teardown. This validates preservation of the managed bootstrap resources, not the contents of every ECR image or the separate DNS and ACM resources.

The full-cycle checks did not independently verify NAT gateways, Elastic IPs, cluster-specific IAM roles or the EKS OIDC provider. Tag-based queries cannot exclude untagged orphan resources. The earlier partial-environment cleanup checks must not be treated as evidence for these resources in the second cycle.

## Remaining work and limitations

- The full EKS provisioning/destruction cycle is validated. Independent residual-resource checks noted above remain a limitation.
- Metrics Server readiness, actual IMDS isolation and independent OIDC/IRSA association verification remain unverified.
- Human Kubernetes access is deferred; the automation role is cluster administrator.
- Harden public API connectivity, control plane logging, IAM scope and workflow supply-chain controls later. Negative authorization tests have not been performed. The successful run reported a non-blocking Node.js 20 action deprecation warning.
- Single NAT gateway trades availability for lower lab cost. EKS, EC2, NAT and EBS incur charges while running; persistent ECR and S3 storage may continue to incur charges after teardown.
- Argo CD, AWS Load Balancer Controller, application GitOps deployment, DNS/HTTPS, source-to-website promotion and rollback remain future milestones.
