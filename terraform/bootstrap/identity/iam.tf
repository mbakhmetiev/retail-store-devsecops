resource "aws_iam_role" "github_ecr_publish" {
  name                 = "retail-store-github-ecr-publish"
  description          = "GitHub Actions role for publishing application images to ECR"
  max_session_duration = 3600

  assume_role_policy = templatefile(
    "${path.module}/policies/github-trust.json.tftpl",
    {
      oidc_provider_arn   = aws_iam_openid_connect_provider.github.arn
      oidc_provider_host  = local.github_oidc_host
      github_oidc_subject = var.github_oidc_subject
    }
  )

  tags = {
    Name = "retail-store-github-ecr-publish"
  }
}

resource "aws_iam_role_policy" "github_ecr_publish" {
  name = "ecr-image-publishing"
  role = aws_iam_role.github_ecr_publish.name

  policy = templatefile(
    "${path.module}/policies/ecr-publish.json.tftpl",
    {
      ecr_repository_arns = local.ecr_repository_arns
    }
  )
}

resource "aws_iam_role" "github_infra_deploy" {
  name                 = "retail-store-github-infra-deploy"
  description          = "GitHub Actions role for managing disposable AWS infrastructure"
  max_session_duration = 3600

  assume_role_policy = templatefile(
    "${path.module}/policies/github-trust.json.tftpl",
    {
      oidc_provider_arn   = aws_iam_openid_connect_provider.github.arn
      oidc_provider_host  = local.github_oidc_host
      github_oidc_subject = var.github_infra_oidc_subject
    }
  )

  tags = {
    Name = "retail-store-github-infra-deploy"
  }
}

resource "aws_iam_role_policy" "github_infra_deploy" {
  name = "eks-infrastructure-management"
  role = aws_iam_role.github_infra_deploy.name

  policy = templatefile(
    "${path.module}/policies/eks-deploy.json.tftpl",
    {
      partition                               = local.partition
      account_id                              = local.account_id
      aws_region                              = var.aws_region
      eksctl_resource_prefix                  = local.eksctl_resource_prefix
      aws_load_balancer_controller_policy_arn = aws_iam_policy.aws_load_balancer_controller.arn
      app_domain                              = lower(trimsuffix(var.app_domain, "."))
      route53_hosted_zone_id                  = var.route53_hosted_zone_id
    }
  )
}

resource "aws_iam_policy" "aws_load_balancer_controller" {
  name        = "retail-store-aws-load-balancer-controller"
  description = "AWS Load Balancer Controller v3.7.1 permissions"

  policy = file("${path.module}/policies/aws-load-balancer-controller.json")

  tags = {
    Name = "retail-store-aws-load-balancer-controller"
  }
}
