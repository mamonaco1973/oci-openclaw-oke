# ==============================================================================
# share.tf - the shared file system
# ------------------------------------------------------------------------------
# One File Storage share for home folders and team data, the same files in every
# session. NFS keeps each file's Linux owner and permissions, and those are
# what keep one user out of another's home.
#
# NFS has no password: whoever can reach the share can mount it. So only the
# cluster's servers can. Pods have addresses of their own here, and the rules
# below leave them out.
# ==============================================================================

data "oci_identity_availability_domains" "lab" {
  compartment_id = local.dir.tenancy_ocid
}

locals {
  # The servers are in the same one (04-oke/node_pools.tf).
  availability_domain = (
    data.oci_identity_availability_domains.lab.availability_domains[0].name
  )
}

resource "oci_file_storage_file_system" "nfs" {
  availability_domain = local.availability_domain
  compartment_id      = local.dir.compartment_ocid
  display_name        = "openclaw-oke-nfs"
  freeform_tags       = local.dir.tags
}

resource "oci_file_storage_mount_target" "nfs" {
  availability_domain = local.availability_domain
  compartment_id      = local.dir.compartment_ocid
  subnet_id           = local.dir.subnet_ids["storage"]
  display_name        = "openclaw-oke-nfs"
  nsg_ids             = [oci_core_network_security_group.nfs.id]
  freeform_tags       = local.dir.tags
}

resource "oci_file_storage_export" "nfs" {
  export_set_id  = oci_file_storage_mount_target.nfs.export_set_id
  file_system_id = oci_file_storage_file_system.nfs.id
  path           = "/openclaw"

  # Root is needed to make home folders.
  export_options {
    source                         = local.dir.cidrs["nodes"]
    access                         = "READ_WRITE"
    identity_squash                = "NONE"
    require_privileged_source_port = true
  }
}

# ==============================================================================
# WHO MAY CONNECT
# ==============================================================================

resource "oci_core_network_security_group" "nfs" {
  compartment_id = local.dir.compartment_ocid
  vcn_id         = local.dir.vcn_id
  display_name   = "openclaw-oke-nfs"
  freeform_tags  = local.dir.tags
}

# 111 finds the service; 2048 to 2050 carry it.
resource "oci_core_network_security_group_security_rule" "nfs_tcp" {
  for_each = { portmapper = [111, 111], nfs = [2048, 2050] }

  network_security_group_id = oci_core_network_security_group.nfs.id
  description               = each.key
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = local.dir.cidrs["nodes"]

  tcp_options {
    destination_port_range {
      min = each.value[0]
      max = each.value[1]
    }
  }
}

resource "oci_core_network_security_group_security_rule" "nfs_udp" {
  for_each = { portmapper = 111, mount = 2048 }

  network_security_group_id = oci_core_network_security_group.nfs.id
  description               = each.key
  direction                 = "INGRESS"
  protocol                  = "17"
  source                    = local.dir.cidrs["nodes"]

  udp_options {
    destination_port_range {
      min = each.value
      max = each.value
    }
  }
}

output "availability_domain" { value = local.availability_domain }
output "nfs_ip" { value = oci_file_storage_mount_target.nfs.ip_address }
output "nfs_handle" {
  value = join(":", [oci_file_storage_file_system.nfs.id,
    oci_file_storage_mount_target.nfs.ip_address,
  oci_file_storage_export.nfs.path])
}
