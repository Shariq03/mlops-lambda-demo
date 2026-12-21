terraform {
  required_version = ">= 1.10"

  backend "s3" {
    bucket       = "shariq03-mlops-tfstate"
    key          = "shared/terraform.tfstate"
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
      Stack     = "shared"
    }
  }
}

# One repository for all environments: the same image is built once and promoted
# dev -> staging -> prod, so it must not belong to any single environment.
resource "aws_ecr_repository" "app" {
  name = "mlops-iris"

  # Tags are git SHAs. Immutable means a tag can never be silently overwritten.
  image_tag_mutability = "IMMUTABLE"

  # Lets `terraform destroy` delete the repo even though it contains images.
  force_delete = true

  image_scanning_configuration {
    scan_on_push = true
  }
}

# Images are large and storage is billed, so keep only the most recent few.
resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 3 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 3
      }
      action = { type = "expire" }
    }]
  })
}

output "repository_url" {
  value = aws_ecr_repository.app.repository_url
}

output "repository_name" {
  value = aws_ecr_repository.app.name
}
