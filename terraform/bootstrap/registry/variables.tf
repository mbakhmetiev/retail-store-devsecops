variable "aws_region" {
  description = "AWS region"
  type        = string
}

variable "ecr_repository_prefix" {
  description = "Prefix for private ECR repository names"
  type        = string
}

variable "ecr_repository_names" {
  description = "Container components requiring private ECR repositories"
  type        = set(string)
}
