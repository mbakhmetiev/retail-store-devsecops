resource "aws_ecr_repository" "images" {
  for_each = var.ecr_repository_names

  name                 = "${var.ecr_repository_prefix}-${each.key}"
  image_tag_mutability = "IMMUTABLE"
  # Allow complete teardown of disposable lab repositories.
  force_delete = true

  encryption_configuration {
    encryption_type = "AES256"
  }

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name    = "${var.ecr_repository_prefix}-${each.key}"
    Service = each.key
  }
}
