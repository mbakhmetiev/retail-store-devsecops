# AWS Load Balancer Controller

## Overview

The AWS Load Balancer Controller provides integration between Kubernetes networking resources and AWS Elastic Load Balancing.

In this project, the controller enables application exposure through Kubernetes Ingress resources and AWS Application Load Balancers (ALBs).

The controller is installed automatically during environment provisioning, following the creation of the EKS cluster and the installation of Argo CD.

## Architecture and responsibilities

The implementation separates infrastructure provisioning, application deployment and load balancer reconciliation.

- **Terraform:** manages the persistent IAM policy required by the controller.
- **GitHub Actions:** orchestrates infrastructure provisioning and platform bootstrap.
- **eksctl:** creates the cluster-specific IAM role and Kubernetes ServiceAccount.
- **Helm:** installs the AWS Load Balancer Controller and its Kubernetes resources.
- **Argo CD:** manages application desired state, including future Ingress resources.
- **AWS Load Balancer Controller:** reconciles Kubernetes networking resources with AWS load balancers, target groups and associated resources.

```mermaid
flowchart TD
    TF[Terraform persistent foundation] --> POLICY[Controller IAM policy]
    GH[GitHub Actions] --> EKS[EKS cluster]
    GH --> IRSA[eksctl IRSA provisioning]
    GH --> HELM[Helm installation]
    EKS --> OIDC[EKS OIDC provider]
    OIDC --> ROLE[Controller IAM role]
    POLICY --> ROLE
    IRSA --> ROLE
    IRSA --> SA[Kubernetes ServiceAccount]
    HELM --> LBC[AWS Load Balancer Controller]
    SA --> LBC
    ROLE --> LBC
    ARGO[Argo CD] -.-> ING[Application Ingress]
    ING -.-> LBC
    LBC -.-> ALB[Application Load Balancer]
    ALB -.-> PODS[Application pods]
```

Application exposure is managed by the deployment workflow through the AWS Load Balancer Controller and Route 53.

## Persistent and disposable resources

| Resource                       | Management                   | Lifecycle                    |
| ------------------------------ | ---------------------------- | ---------------------------- |
| Controller IAM policy          | Terraform                    | Persistent                   |
| GitHub infrastructure IAM role | Terraform                    | Persistent                   |
| EKS OIDC provider              | eksctl                       | Disposable                   |
| Controller IAM role            | eksctl / CloudFormation      | Disposable                   |
| Kubernetes ServiceAccount      | eksctl                       | Disposable                   |
| Controller deployment          | Helm                         | Disposable                   |
| Kubernetes RBAC and CRDs       | Helm                         | Disposable with cluster      |
| Application Load Balancer      | AWS Load Balancer Controller | Disposable, future milestone |

The persistent IAM policy is reused across environment provisioning cycles. Each EKS cluster receives its own OIDC provider and dedicated controller IAM role.

## IAM configuration

### Persistent IAM policy

The controller uses the upstream IAM policy corresponding to AWS Load Balancer Controller v3.7.1.

The policy is retained in:

```text
terraform/bootstrap/identity/policies/aws-load-balancer-controller.json
```

The upstream source is:

https://github.com/kubernetes-sigs/aws-load-balancer-controller/blob/v3.7.1/docs/install/iam_policy.json

Terraform creates the customer-managed policy named:

```text
retail-store-aws-load-balancer-controller
```

The policy ARN is exposed through the Terraform output:

```text
aws_load_balancer_controller_policy_arn
```

The repository configuration script retrieves this output and publishes it as the GitHub Actions variable:

```text
AWS_LBC_POLICY_ARN
```

After applying changes to the persistent identity configuration, synchronize the repository variables:

```bash
./scripts/configure-github.sh
```

### Infrastructure deployment permissions

The GitHub infrastructure deployment role is authorized to attach and detach the controller policy to the explicitly named controller IAM role.

This permission is defined in:

```text
terraform/bootstrap/identity/policies/eks-deploy.json.tftpl
```

The policy attachment permission is restricted by both the IAM role ARN and the intended managed policy ARN.

### Workload identity federation

The controller uses IAM Roles for Service Accounts (IRSA) to obtain temporary AWS credentials.

It does not require static AWS access keys or the GitHub Actions infrastructure deployment credentials.

The IAM role follows the naming convention:

```text
eksctl-${EKS_CLUSTER_NAME}-aws-load-balancer-controller
```

The trust policy restricts role assumption using:

- The OIDC provider associated with the current EKS cluster.
- The `sts:AssumeRoleWithWebIdentity` action.
- The exact audience `sts.amazonaws.com`.
- The exact subject `system:serviceaccount:kube-system:aws-load-balancer-controller`.

This separates infrastructure provisioning permissions from controller runtime permissions.

## Helm deployment profile

The controller configuration is maintained in:

```text
deploy/aws-load-balancer-controller/values.yaml
```

The deployment profile is:

```yaml
replicaCount: 1

serviceAccount:
  create: false
  name: aws-load-balancer-controller

defaultTargetType: ip

enableServiceMutatorWebhook: false
```

### Configuration rationale

- A single replica is sufficient for the disposable lab environment.
- ServiceAccount creation is delegated to eksctl to maintain ownership of the IRSA configuration.
- IP target mode allows application pod IP addresses to be registered directly as load balancer targets.
- The Service mutator webhook is disabled because application exposure is intended to be managed through Ingress resources.

The deployment is intentionally non-HA. Controller or webhook unavailability may temporarily affect reconciliation and applicable Kubernetes admission operations.

## Local configuration validation

Retrieve the pinned Helm chart:

```bash
helm repo add eks https://aws.github.io/eks-charts
helm repo update eks

helm pull eks/aws-load-balancer-controller \
  --version 3.7.1 \
  --untar \
  --untardir /tmp
```

Validate the deployment profile:

```bash
helm lint /tmp/aws-load-balancer-controller \
  --values deploy/aws-load-balancer-controller/values.yaml \
  --kube-version 1.36.0 \
  --set clusterName="$EKS_CLUSTER_NAME" \
  --set region="$AWS_REGION" \
  --set vpcId=vpc-0123456789abcdef0
```

Render the Kubernetes resources for inspection:

```bash
helm template aws-load-balancer-controller \
  /tmp/aws-load-balancer-controller \
  --namespace kube-system \
  --values deploy/aws-load-balancer-controller/values.yaml \
  --kube-version 1.36.0 \
  --set clusterName="$EKS_CLUSTER_NAME" \
  --set region="$AWS_REGION" \
  --set vpcId=vpc-0123456789abcdef0 \
  --include-crds \
  > /tmp/aws-lbc-rendered.yaml
```

The placeholder VPC ID is used exclusively for local rendering.

The rendered manifest must not be applied or committed to the repository. It may contain generated webhook TLS credentials.

Remove the temporary manifest after inspection:

```bash
rm -f /tmp/aws-lbc-rendered.yaml
```

## Automated provisioning

The controller is integrated into:

```text
.github/workflows/deploy-environment.yml
```

The provisioning sequence is:

1. Create the EKS cluster and managed node group.
2. Verify EKS infrastructure.
3. Install and verify Argo CD.
4. Create the AWS Load Balancer Controller identity.
5. Install the AWS Load Balancer Controller.
6. Verify controller deployment.

### Create the controller identity

The workflow creates the IAM role and Kubernetes ServiceAccount:

```bash
eksctl create iamserviceaccount \
  --cluster "$EKS_CLUSTER_NAME" \
  --region "$AWS_REGION" \
  --namespace kube-system \
  --name aws-load-balancer-controller \
  --role-name "eksctl-${EKS_CLUSTER_NAME}-aws-load-balancer-controller" \
  --attach-policy-arn "$AWS_LBC_POLICY_ARN" \
  --approve
```

### Install the controller

The workflow retrieves the VPC ID from the newly provisioned EKS cluster:

```bash
VPC_ID=$(aws eks describe-cluster \
  --name "$EKS_CLUSTER_NAME" \
  --region "$AWS_REGION" \
  --query 'cluster.resourcesVpcConfig.vpcId' \
  --output text)
```

The controller is installed using the pinned Helm chart:

```bash
helm repo add eks https://aws.github.io/eks-charts
helm repo update eks

helm upgrade --install aws-load-balancer-controller \
  eks/aws-load-balancer-controller \
  --version 3.7.1 \
  --namespace kube-system \
  --values deploy/aws-load-balancer-controller/values.yaml \
  --set clusterName="$EKS_CLUSTER_NAME" \
  --set region="$AWS_REGION" \
  --set vpcId="$VPC_ID" \
  --wait \
  --timeout 10m
```

The VPC ID is discovered dynamically rather than stored as persistent configuration.

## Deployment verification

The provisioning workflow verifies:

- Helm release status.
- Kubernetes deployment rollout.
- ServiceAccount configuration and IAM role annotation.
- Controller pod status.
- ALB IngressClass.
- Controller CRDs.
- Controller startup logs.

The following commands require an authorized Kubernetes identity:

```bash
helm status aws-load-balancer-controller \
  --namespace kube-system

kubectl rollout status \
  deployment/aws-load-balancer-controller \
  --namespace kube-system \
  --timeout=120s

kubectl get serviceaccount aws-load-balancer-controller \
  --namespace kube-system -o yaml

kubectl get pods \
  --namespace kube-system \
  -l app.kubernetes.io/name=aws-load-balancer-controller \
  -o wide

kubectl get ingressclass alb

kubectl get crds -o name | grep elbv2.k8s.aws

kubectl logs deployment/aws-load-balancer-controller \
  --namespace kube-system \
  --tail=100
```

Local Kubernetes administrative access is not required for automated provisioning. The GitHub Actions infrastructure identity performs these checks.

### Independent IAM verification

Inspect the controller IAM role:

```bash
LBC_ROLE_NAME="eksctl-${EKS_CLUSTER_NAME}-aws-load-balancer-controller"

aws iam get-role \
  --role-name "$LBC_ROLE_NAME" \
  --query 'Role.{Arn:Arn,TrustPolicy:AssumeRolePolicyDocument}' \
  --output json
```

Inspect attached managed policies:

```bash
aws iam list-attached-role-policies \
  --role-name "$LBC_ROLE_NAME" \
  --output json
```

Inspect inline policies:

```bash
aws iam list-role-policies \
  --role-name "$LBC_ROLE_NAME" \
  --output json
```

Retrieve the current cluster OIDC issuer:

```bash
aws eks describe-cluster \
  --name "$EKS_CLUSTER_NAME" \
  --region "$AWS_REGION" \
  --query 'cluster.identity.oidc.issuer' \
  --output text
```

Verify that the trust policy references the current cluster OIDC provider, restricts role assumption to the intended ServiceAccount and audience, and that only the intended managed policy is attached.

No additional inline policies are expected.

## Environment destruction

Before destruction, capture the cluster-specific OIDC provider ARN:

```bash
EKS_OIDC_ISSUER=$(aws eks describe-cluster \
  --name "$EKS_CLUSTER_NAME" \
  --region "$AWS_REGION" \
  --query 'cluster.identity.oidc.issuer' \
  --output text)

EKS_OIDC_PROVIDER_ARN="arn:aws:iam::$(aws sts get-caller-identity \
  --query Account --output text):oidc-provider/${EKS_OIDC_ISSUER#https://}"
```

Trigger the existing destruction workflow:

```bash
gh workflow run destroy-environment.yml --ref main

gh run watch
```

At the platform bootstrap stage, no application Ingress or application load balancer has been created.

The existing eksctl destruction procedure removes the EKS cluster, its associated CloudFormation stacks, the controller IAM role and the cluster-specific OIDC provider.

### Application teardown requirements

Once application exposure is implemented, application-managed AWS resources must be removed before destroying the EKS cluster.

The intended destruction sequence is:

1. Remove application DNS records managed by the deployment lifecycle.
2. Remove application Ingress resources while the controller is operational.
3. Verify deletion of associated load balancers and target groups.
4. Destroy the EKS environment.
5. Verify infrastructure and IAM cleanup.

Application teardown is implemented in the destruction workflow. End-to-end validation of the current modular lifecycle remains pending.

## Post-destruction verification

Verify that the controller IAM role has been deleted:

```bash
aws iam get-role \
  --role-name "eksctl-${EKS_CLUSTER_NAME}-aws-load-balancer-controller"
```

Expected result: `NoSuchEntity`.

Verify that the cluster-specific OIDC provider has been deleted:

```bash
aws iam get-open-id-connect-provider \
  --open-id-connect-provider-arn "$EKS_OIDC_PROVIDER_ARN"
```

Expected result: `NoSuchEntity`.

Verify that the persistent controller policy remains available:

```bash
aws iam get-policy \
  --policy-arn "$(terraform \
    -chdir=terraform/bootstrap/identity \
    output -raw aws_load_balancer_controller_policy_arn)" \
  --query 'Policy.{Name:PolicyName,Attachments:AttachmentCount,Version:DefaultVersionId}' \
  --output json
```

Expected result for the current policy version:

```json
{
  "Name": "retail-store-aws-load-balancer-controller",
  "Attachments": 0,
  "Version": "v1"
}
```

Perform the infrastructure cleanup checks documented in [EKS provisioning](eks-provisioning.md).

Additionally, inspect regional load balancers:

```bash
aws elbv2 describe-load-balancers \
  --region "$AWS_REGION" \
  --query 'LoadBalancers[].{Name:LoadBalancerName,Type:Type,VPC:VpcId}' \
  --output json
```

Regional queries may include unrelated resources. Their presence does not necessarily indicate a project cleanup failure.

## Security considerations and limitations

The implementation establishes dedicated workload identity federation, temporary AWS credentials and separation between provisioning and runtime identities.

The following limitations are deliberately retained at this stage:

- The upstream controller IAM policy is retained without additional per-cluster permission hardening.
- The controller is deployed with a single replica.
- Upstream Kubernetes RBAC, CRDs and admission webhooks are retained.
- Actual ALB provisioning, target registration and reconciliation have not yet been exercised.
- Successful deployment and trust policy verification do not constitute independent observation of the controller's STS session.
- Application-aware load balancer teardown remains to be implemented.

These limitations are consistent with the current disposable platform bootstrap scope.
