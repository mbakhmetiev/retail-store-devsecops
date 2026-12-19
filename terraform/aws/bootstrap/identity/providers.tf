provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "retail-store-devsecops"
      Component = "bootstrap"
      ManagedBy = "Terraform"
      Lifecycle = "persistent"
    }
  }
}
