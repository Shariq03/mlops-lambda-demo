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

  # GitHub's OIDC `sub` claim embeds the immutable numeric IDs of the owner and the repo,
  # e.g. repo:Shariq03@24293514/mlops-lambda-demo@1504556887:ref:refs/heads/main
  # Matching IDs (not just names) also stops someone who later registers a renamed or deleted
  # repo name from impersonating this one. Look the IDs up with:
  #   gh api repos/Shariq03/mlops-lambda-demo --jq '.id, .owner.id'
  github_subject = "repo:Shariq03@24293514/mlops-lambda-demo@1504556887"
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

# --- Keyless CI identity via OIDC (Phase 4, step 2) ------------------------------------
# GitHub signs a short-lived token for every workflow run. AWS verifies the signature against
# GitHub's public keys, checks the claims against the trust policy below, and hands back
# credentials that expire in an hour. Nothing secret is stored anywhere.
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "github_trust" {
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

    # The important line: only workflows of this repo, running on main, may assume the role.
    # A fork, another repo, or a feature branch gets a token with a different `sub` and is refused.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${local.github_subject}:ref:refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  name                 = "github-deploy"
  assume_role_policy   = data.aws_iam_policy_document.github_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "github_deploy" {
  role       = aws_iam_role.github_deploy.name
  policy_arn = aws_iam_policy.deploy.arn
}

output "github_deploy_role_arn" {
  value = aws_iam_role.github_deploy.arn
}

output "deploy_policy_arn" {
  value = aws_iam_policy.deploy.arn
}

output "deployer_user" {
  value = aws_iam_user.github_deployer.name
}
