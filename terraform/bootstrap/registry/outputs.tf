output "ecr_repository_urls" {
  description = "ECR repository URLs by application component"
  value = {
    for name, repository in aws_ecr_repository.images :
    name => repository.repository_url
  }
}

output "ecr_repository_arns" {
  description = "ECR repository ARNs by application component"
  value = {
    for name, repository in aws_ecr_repository.images :
    name => repository.arn
  }
}

output "ecr_registry" {
  description = "Private ECR registry hostname"
  value       = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.aws_region}.${data.aws_partition.current.dns_suffix}"
}
