# ==============================================================================
# registry.tf - a repository for each of the five images
# ------------------------------------------------------------------------------
# Private. apply.sh pushes with a login that lasts an hour, and the cluster's
# servers pull with their own identity (04-oke/iam.tf), so there is no registry
# password to store.
# ==============================================================================

data "oci_objectstorage_namespace" "lab" {
  compartment_id = local.dir.tenancy_ocid
}

locals {
  registry_host = "${local.dir.region}.ocir.io"
  images        = toset(["session", "vscode", "web", "shinyproxy", "litellm"])
}

resource "oci_artifacts_container_repository" "lab" {
  for_each = local.images

  compartment_id = local.dir.compartment_ocid
  display_name   = "openclaw-oke/openclaw-${each.key}"
  is_public      = false
  freeform_tags  = local.dir.tags
}

output "registry_host" { value = local.registry_host }
output "registry" {
  value = join("/", [local.registry_host,
  data.oci_objectstorage_namespace.lab.namespace, "openclaw-oke"])
}
