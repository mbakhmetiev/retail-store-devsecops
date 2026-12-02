output "github_ecr_publish_role_arn" {
  description = "IAM role ARN used by GitHub Actions to publish images to ECR"
  value       = aws_iam_role.github_ecr_publish.arn
}
