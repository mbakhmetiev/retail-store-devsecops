output "github_oidc_provider_arn" {
  description = "ARN of the GitHub Actions OIDC identity provider"
  value       = aws_iam_openid_connect_provider.github.arn
}

output "ecr_repository_urls" {
  description = "Private ECR repository URLs by component"

  value = {
    for name, repository in aws_ecr_repository.images :
    name => repository.repository_url
  }
}

output "ecr_repository_arns" {
  description = "Private ECR repository ARNs by component"

  value = {
    for name, repository in aws_ecr_repository.images :
    name => repository.arn
  }
}

output "ecr_registry" {
  description = "Private ECR registry endpoint"

  value = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.aws_region}.${data.aws_partition.current.dns_suffix}"
}
