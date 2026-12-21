terraform {
  required_version = ">= 1.10"

  backend "s3" {
    bucket       = "shariq03-mlops-tfstate"
    key          = "dev/terraform.tfstate"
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
      Project     = "mlops-lambda-demo"
      ManagedBy   = "terraform"
      Environment = "dev"
    }
  }
}

variable "image_tag" {
  description = "Tag of the image in ECR to run (the git SHA, or manual-N when pushed by hand)."
  type        = string
}

# The repository belongs to the `shared` stack; this environment only reads it.
data "aws_ecr_repository" "app" {
  name = "mlops-iris"
}

module "api" {
  source = "../../modules/api"

  name      = "mlops-iris-dev"
  image_uri = "${data.aws_ecr_repository.app.repository_url}:${var.image_tag}"
}

output "function_url" {
  value = module.api.function_url
}

output "log_group_name" {
  value = module.api.log_group_name
}
