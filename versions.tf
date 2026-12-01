# SPDX-License-Identifier: Apache-2.0
# One module, one region. Tested on Terraform and OpenTofu, the newest release and 1.8 of
# each, against mock providers; ci/pins.env names the exact versions.

terraform {
  required_version = ">= 1.8.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.73, < 7"
    }
  }
}

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  account = data.aws_caller_identity.current.account_id
  zones   = slice(data.aws_availability_zones.available.names, 0, 2)
}
