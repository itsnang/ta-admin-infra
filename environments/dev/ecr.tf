locals {
  ecr_repos = toset(["api", "web"])
}

resource "aws_ecr_repository" "app" {
  for_each             = local.ecr_repos
  name                 = "${local.name_prefix}-${each.key}"
  image_tag_mutability = "MUTABLE"
  force_delete         = true # Dev only — lets terraform destroy clean up images

  image_scanning_configuration {
    scan_on_push = true
  }
}

# Keep only the 5 newest images per repo so ECR stays inside the 500 MB Free Tier
resource "aws_ecr_lifecycle_policy" "app" {
  for_each   = local.ecr_repos
  repository = aws_ecr_repository.app[each.key].name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Keep last 5 images"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 5
        }
        action = { type = "expire" }
      }
    ]
  })
}
