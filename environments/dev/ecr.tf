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

# Keep only the 10 newest images per repo so active tags aren't expired during rapid pushes
resource "aws_ecr_lifecycle_policy" "app" {
  for_each   = local.ecr_repos
  repository = aws_ecr_repository.app[each.key].name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Keep last 10 images"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 10
        }
        action = { type = "expire" }
      }
    ]
  })
}
