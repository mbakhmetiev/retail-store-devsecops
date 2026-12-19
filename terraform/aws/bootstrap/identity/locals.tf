locals {
  ecr_repository_arns = [
    for name in sort(tolist(var.ecr_repository_names)) :
    "arn:${data.aws_partition.current.partition}:ecr:${var.aws_region}:${data.aws_caller_identity.current.account_id}:repository/${var.ecr_repository_prefix}-${name}"
  ]

  github_oidc_host = trimprefix(
    aws_iam_openid_connect_provider.github.url,
    "https://"
  )

  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition

  eksctl_resource_prefix = "eksctl-${var.eks_cluster_name}-"
}
