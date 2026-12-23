terraform {
  required_version = ">= 1.10"

  backend "s3" {
    bucket       = "shariq03-mlops-tfstate"
    key          = "ci-access/terraform.tfstate"
    region       = "ap-southeast-2"
    encrypt      = true
    use_lockfile = true
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "ap-southeast-2"

  default_tags {
    tags = {
      Project   = "mlops-lambda-demo"
      ManagedBy = "terraform"
      Stack     = "ci-access"
    }
  }
}

data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  region     = "ap-southeast-2"
  state_arn  = "arn:aws:s3:::shariq03-mlops-tfstate"
}

# Exactly what the deploy pipeline needs: push images, and run `terraform apply` for the
# environment stacks. Everything is limited by name, so it can touch `mlops-iris-*` resources
# and the dev/staging/prod state files, and nothing else (not the state bucket itself, not the
# shared stack, not this stack).
data "aws_iam_policy_document" "deploy" {
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "EcrPushAndRead"
    actions = [
      "ecr:DescribeRepositories",
      "ecr:DescribeImages",
      "ecr:ListImages",
      "ecr:ListTagsForResource",
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
    ]
    resources = ["arn:aws:ecr:${local.region}:${local.account_id}:repository/mlops-iris"]
  }

  statement {
    sid       = "TerraformStateList"
    actions   = ["s3:ListBucket"]
    resources = [local.state_arn]

    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["dev/*", "staging/*", "prod/*"]
    }
  }

  statement {
    sid       = "TerraformStateObjects"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.state_arn}/dev/*", "${local.state_arn}/staging/*", "${local.state_arn}/prod/*"]
  }

  statement {
    sid     = "Lambda"
    actions = ["lambda:*"]
    resources = [
      "arn:aws:lambda:${local.region}:${local.account_id}:function:mlops-iris-*",
    ]
  }

  statement {
    sid = "ExecutionRole"
    actions = [
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:GetRole",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:ListRoleTags",
      "iam:UpdateAssumeRolePolicy",
      "iam:ListRolePolicies",
      "iam:ListAttachedRolePolicies",
      "iam:DetachRolePolicy",
    ]
    resources = ["arn:aws:iam::${local.account_id}:role/mlops-iris-*-exec"]
  }

  statement {
    sid       = "AttachOnlyBasicExecution"
    actions   = ["iam:AttachRolePolicy"]
    resources = ["arn:aws:iam::${local.account_id}:role/mlops-iris-*-exec"]

    condition {
      test     = "ArnEquals"
      variable = "iam:PolicyARN"
      values   = ["arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"]
    }
  }

  statement {
    sid       = "PassRoleToLambdaOnly"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/mlops-iris-*-exec"]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com"]
    }
  }

  statement {
    sid     = "LogGroups"
    actions = ["logs:*"]
    resources = [
      "arn:aws:logs:${local.region}:${local.account_id}:log-group:/aws/lambda/mlops-iris-*",
      "arn:aws:logs:${local.region}:${local.account_id}:log-group:/aws/lambda/mlops-iris-*:*",
    ]
  }

  statement {
    sid       = "LogGroupDiscovery"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "deploy" {
  name   = "mlops-iris-deploy"
  policy = data.aws_iam_policy_document.deploy.json
}

# --- Key-based CI identity (Phase 4, step 1) -------------------------------------------
# A long-lived user whose access key is stored in GitHub secrets. Replaced by an OIDC role
# in step 2, after which this user and its key are deleted.
resource "aws_iam_user" "github_deployer" {
  name = "github-deployer"
}

resource "aws_iam_user_policy_attachment" "github_deployer" {
  user       = aws_iam_user.github_deployer.name
  policy_arn = aws_iam_policy.deploy.arn
}

output "deploy_policy_arn" {
  value = aws_iam_policy.deploy.arn
}

output "deployer_user" {
  value = aws_iam_user.github_deployer.name
}
