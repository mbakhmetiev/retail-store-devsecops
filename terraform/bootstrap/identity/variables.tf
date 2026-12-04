variable "aws_region" {
  description = "AWS region"
  type        = string
}

variable "github_repository" {
  description = "GitHub repository in owner/repository format"
  type        = string
}

variable "ecr_repository_prefix" {
  description = "Prefix used for ECR repository names"
  type        = string
}

variable "ecr_repository_names" {
  description = "Application components with dedicated ECR repositories"
  type        = set(string)
}

variable "github_oidc_subject" {
  description = "Exact GitHub Actions OIDC subject authorized to assume the AWS role"
  type        = string
}

variable "github_infra_oidc_subject" {
  description = "Exact GitHub Actions OIDC subject authorized to manage disposable infrastructure"
  type        = string
}

variable "eks_cluster_name" {
  description = "Name of the disposable EKS cluster managed by GitHub Actions"
  type        = string
}
