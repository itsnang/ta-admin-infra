# Trusts GitHub Actions OIDC tokens so CI/CD deploys with ZERO static AWS access keys
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  # Official GitHub OIDC intermediate CA thumbprints (required by Terraform AWS provider v5)
  thumbprint_list = [
    "6938fd4d98bab03faadb97b34396831e3780aea1",
    "1c58a3a8518e8759bf075b76b750d4f2df264fcd",
  ]
}

locals {
  # Exact GitHub OIDC `sub` claims (includes immutable owner_id & repo_id — verified via CloudTrail)
  github_deploy_repos = [
    "repo:itsnang@102608729/ta-admin-api@1454785181:ref:refs/heads/develop",
    "repo:itsnang@102608729/ta-admin@1353437485:ref:refs/heads/develop",
  ]
}

# Trust policy: ONLY GitHub Actions running on `develop` in these 2 repos may assume this role
data "aws_iam_policy_document" "github_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.github_deploy_repos
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  name               = "${local.name_prefix}-github-deploy-role"
  assume_role_policy = data.aws_iam_policy_document.github_assume.json
}

# Least-privilege CI/CD policy: push to our 2 ECR repos + run SSM deploy on THIS EC2 only
data "aws_iam_policy_document" "github_deploy" {
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "EcrPushAppRepos"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = values(aws_ecr_repository.app)[*].arn
  }

  statement {
    sid     = "SsmRunDeployOnEc2"
    actions = ["ssm:SendCommand"]
    resources = [
      "arn:aws:ssm:${var.aws_region}::document/AWS-RunShellScript",
      aws_instance.app.arn,
    ]
  }

  statement {
    sid       = "SsmReadCommandStatus"
    actions   = ["ssm:GetCommandInvocation"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "github_deploy" {
  name   = "${local.name_prefix}-github-deploy-policy"
  policy = data.aws_iam_policy_document.github_deploy.json
}

resource "aws_iam_role_policy_attachment" "github_deploy" {
  role       = aws_iam_role.github_deploy.name
  policy_arn = aws_iam_policy.github_deploy.arn
}

output "github_deploy_role_arn" {
  description = "IAM Role ARN for GitHub Actions OIDC (set as AWS_DEPLOY_ROLE_ARN repo variable)"
  value       = aws_iam_role.github_deploy.arn
}
