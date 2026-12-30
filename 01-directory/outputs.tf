# ==============================================================================
# outputs.tf - what the later phases and get_password.sh need
# ------------------------------------------------------------------------------
# ==============================================================================

output "tenancy_ocid" { value = var.tenancy_ocid }
output "compartment_ocid" { value = var.compartment_ocid }
output "region" { value = var.region }
output "tags" { value = local.tags }
output "vcn_id" { value = oci_core_vcn.lab.id }
output "dc_ip" { value = module.mini_ad.dns_server }

output "subnet_ids" {
  value = merge(
    { for name, subnet in oci_core_subnet.private : name => subnet.id },
    { for name, subnet in oci_core_subnet.public : name => subnet.id }
  )
}
output "cidrs" { value = merge(local.private_subnets, local.public_subnets) }

output "passwords" {
  value = merge(local.passwords, {
    for name, secret in random_password.service : name => secret.result
  })
  sensitive = true
}
