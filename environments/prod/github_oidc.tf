# Supports either creating GitHub OIDC in a fresh company AWS account,
# or reusing an existing one (set create_github_oidc_provider = false in terraform.tfvars).
resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_github_oidc_provider ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  thumbprint_list = [
    "6938fd4d98bab03faadb97b34396831e3780aea1",
    "1c58a3a8518e8759bf075b76b750d4f2df264fcd",
  ]
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 0 : 1
  url   = "https://token.actions.githubusercontent.com"
}

locals {
  github_oidc_arn = var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.github[0].arn
}

# Locked-down SSM document: prod CI can ONLY run /opt/ta-admin/deploy.sh with immutable sha-* tags
resource "aws_ssm_document" "deploy" {
  name            = "${local.name_prefix}-deploy"
  document_type   = "Command"
  document_format = "JSON"

  content = jsonencode({
    schemaVersion = "2.2"
    description   = "Locked-down container rollout for ${local.name_prefix}"
    parameters = {
      service = {
        type          = "String"
        allowedValues = ["api", "web", "all"]
        default       = "all"
      }
      tag = {
        type           = "String"
        allowedPattern = "^sha-[0-9a-f]{7,40}$"
      }
      awsRegion = {
        type           = "String"
        allowedPattern = "^[a-z]{2}-[a-z]+-[0-9]$"
        default        = var.aws_region
      }
      env = {
        type           = "String"
        allowedPattern = "^[a-z0-9-]+$"
        default        = var.env
      }
    }
    mainSteps = [
      {
        action = "aws:runShellScript"
        name   = "deploy"
        inputs = {
          runCommand = [
            "set -euo pipefail",
            "export AWS_REGION='{{ awsRegion }}' ENV='{{ env }}'",
            "case '{{ service }}' in api) export API_TAG='{{ tag }}' ;; web) export WEB_TAG='{{ tag }}' SKIP_MIGRATE='true' ;; all) export API_TAG='{{ tag }}' WEB_TAG='{{ tag }}' ;; esac",
            "/opt/ta-admin/deploy.sh",
          ]
        }
      }
    ]
  })
}

data "aws_iam_policy_document" "github_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.github_oidc_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = var.github_deploy_repos
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  name               = "${local.name_prefix}-github-deploy-role"
  assume_role_policy = data.aws_iam_policy_document.github_assume.json
}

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
      aws_ssm_document.deploy.arn,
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
