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
  }
}

data "terraform_remote_state" "directory" {
  backend = "local"
  config  = { path = "${path.module}/../01-directory/terraform.tfstate" }
}

locals {
  dir = data.terraform_remote_state.directory.outputs
}

provider "oci" {
  region = local.dir.region
}
