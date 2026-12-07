# Example caller: the SIB single-cell transcriptomics course.
#
# Copy this directory into your course repository as `infra/`, point `source` at
# a tagged release of this module, and fill in terraform.tfvars.

terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

# The caller configures the provider; the module inherits it.
provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = var.name
      Course    = "single-cell-transcriptomics"
      ManagedBy = "terraform"
    }
  }
}

variable "region" {
  type    = string
  default = "eu-central-1"
}

variable "name" {
  type = string
}

variable "openrouter_api_key" {
  type      = string
  sensitive = true
}

module "course_server" {
  # Pin a tag. Tracking a branch means an unrelated change to the module can
  # alter a server during a course.
  source = "github.com/sib-swiss/rstudio-server-training?ref=v1.0.0"

  # To develop against a local checkout instead:
  # source = "../.."

  name              = var.name
  availability_zone = "${var.region}a"

  participant_count = 33 # 30 participants + 3 spares
  extra_users       = ["trainer1", "trainer2"]
  group_count       = 4

  # ~12-16 GiB per participant for this workflow
  instance_type  = "r7i.16xlarge"
  data_volume_gb = 600

  rstudio_base_image = "sibswiss/training-singlecell-rstudio:2026.3"

  openrouter_api_key      = var.openrouter_api_key
  llm_budget_per_user_usd = 10
}

# A module's outputs are NOT automatically root outputs. Re-export everything
# the README's operating commands use, or `terraform output -raw instance_id`
# fails with "Output not found".
output "url" {
  value = module.course_server.url
}

output "hostname" {
  value = module.course_server.hostname
}

output "instance_id" {
  value = module.course_server.instance_id
}

output "ssm_command" {
  value = module.course_server.ssm_command
}

output "ssh_command" {
  value = module.course_server.ssh_command
}

output "data_volume_id" {
  value = module.course_server.data_volume_id
}

output "credentials" {
  value     = module.course_server.credentials
  sensitive = true
}
