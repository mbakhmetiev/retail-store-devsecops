output "github_ecr_publish_role_arn" {
  description = "IAM role ARN used by GitHub Actions to publish images to ECR"
  value       = aws_iam_role.github_ecr_publish.arn
}

output "github_infra_deploy_role_arn" {
  description = "IAM role ARN used by GitHub Actions to manage disposable infrastructure"
  value       = aws_iam_role.github_infra_deploy.arn
}

output "aws_load_balancer_controller_policy_arn" {
  description = "IAM policy ARN used by the AWS Load Balancer Controller"
  value       = aws_iam_policy.aws_load_balancer_controller.arn
}
