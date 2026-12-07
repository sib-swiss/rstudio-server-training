terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    cloudinit = {
      source  = "hashicorp/cloudinit"
      version = "~> 2.3"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

# No provider block here, on purpose.
#
# This is a reusable module, so the calling course repository configures the AWS
# provider (region, credentials, default tags) and this module inherits it. A
# provider block inside a module also blocks `for_each` on the module and makes
# the module impossible to remove cleanly. See examples/single-cell/main.tf.
