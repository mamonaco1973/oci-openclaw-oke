# ==============================================================================
# main.tf - provider
# ------------------------------------------------------------------------------
# Everything is named openclaw-oke and tagged lab = oci-openclaw-oke. The
# leftover check in destroy.sh depends on both.
#
# Terraform signs in with ~/.oci/config, the OCI CLI's own file.
# ==============================================================================

terraform {
  required_providers {
    oci = {
      source  = "oracle/oci"
      version = "~> 6.0"
    }
  }
}

locals {
  tags = { lab = "oci-openclaw-oke" }
}

provider "oci" {
  region = var.region
}
