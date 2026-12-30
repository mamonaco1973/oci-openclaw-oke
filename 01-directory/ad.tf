# ==============================================================================
# ad.tf - the mini-AD domain controller
# ------------------------------------------------------------------------------
# One Samba server running Active Directory: sign-in, group membership, and the
# user and group numbers the sessions run under.
# ==============================================================================

# The module requires a key. Nobody signs in to this server.
resource "tls_private_key" "ssh" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

module "mini_ad" {
  source = "github.com/mamonaco1973/module-oci-mini-ad"

  compartment_id    = var.compartment_ocid
  tenancy_ocid      = var.tenancy_ocid
  netbios           = var.netbios
  realm             = var.realm
  dns_zone          = var.dns_zone
  user_base_dn      = var.user_base_dn
  users_json        = local.users_json
  ad_admin_password = random_password.service["admin"].result
  vcn_id            = oci_core_vcn.lab.id
  subnet_ocid       = oci_core_subnet.private["ad"].id
  ssh_public_key    = tls_private_key.ssh.public_key_openssh

  # Everything finds the domain controller by address. The cluster keeps
  # Oracle's DNS, which it needs to reach its own control plane.
  dhcp_update                 = false
  vcn_default_dhcp_options_id = oci_core_vcn.lab.default_dhcp_options_id

  # The server downloads Samba on first boot.
  depends_on = [oci_core_route_table.private]
}

locals {
  users_json = templatefile("./scripts/users.json.template", {
    USER_BASE_DN        = var.user_base_dn
    DNS_ZONE            = var.dns_zone
    REALM               = var.realm
    NETBIOS             = var.netbios
    jsmith_password     = local.passwords["jsmith"]
    edavis_password     = local.passwords["edavis"]
    rpatel_password     = local.passwords["rpatel"]
    akumar_password     = local.passwords["akumar"]
    shinyproxy_password = random_password.service["shinyproxy"].result
  })
}
