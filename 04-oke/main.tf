# ==============================================================================
# main.tf - provider, and what earlier phases built
# ------------------------------------------------------------------------------
# ==============================================================================

terraform {
  required_providers {
    oci = {
      source  = "oracle/oci"
      version = "~> 6.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }
}

data "terraform_remote_state" "directory" {
  backend = "local"
  config  = { path = "${path.module}/../01-directory/terraform.tfstate" }
}

data "terraform_remote_state" "storage" {
  backend = "local"
  config  = { path = "${path.module}/../02-storage/terraform.tfstate" }
}

locals {
  dir     = data.terraform_remote_state.directory.outputs
  storage = data.terraform_remote_state.storage.outputs
}

provider "oci" {
  region = local.dir.region
}
