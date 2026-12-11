locals {
  ecr_repos = toset(["api", "web"])
}

resource "aws_ecr_repository" "app" {
  for_each             = local.ecr_repos
  name                 = "${local.name_prefix}-${each.key}"
  image_tag_mutability = "IMMUTABLE" # Prod releases are immutable sha-<commit> tags
  force_delete         = false

  image_scanning_configuration {
    scan_on_push = true
  }
}

# Keep last 20 immutable release images per service for clean rollbacks
resource "aws_ecr_lifecycle_policy" "app" {
  for_each   = local.ecr_repos
  repository = aws_ecr_repository.app[each.key].name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Keep last 20 images"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 20
        }
        action = { type = "expire" }
      }
    ]
  })
}
