# ==============================================================================
# firewall.tf - who may connect to what in the VCN
# ------------------------------------------------------------------------------
# A second wall behind the network policies in phase 05. Pods can reach each
# other and the Kubernetes API, but not the servers. The file share has its own
# rules in 02-storage.
# ==============================================================================

locals {
  # to, from, protocol and ports. No ports means all of them.
  firewall = {
    api_kubectl  = { to = "api", from = "0.0.0.0/0", ports = [6443, 6443] }
    api_nodes    = { to = "api", from = "nodes", ports = [6443, 6443] }
    api_pods     = { to = "api", from = "pods", ports = [6443, 6443] }
    signin_nodes = { to = "api", from = "nodes", ports = [12250, 12250] }
    signin_pods  = { to = "api", from = "pods", ports = [12250, 12250] }
    nodes_api    = { to = "nodes", from = "api", ports = null }
    nodes_nodes  = { to = "nodes", from = "nodes", ports = null }
    nodes_lb     = { to = "nodes", from = "lb", ports = [30000, 32767] }
    pods_api     = { to = "pods", from = "api", ports = null }
    pods_nodes   = { to = "pods", from = "nodes", ports = null }
    pods_pods    = { to = "pods", from = "pods", ports = null }
    lb_https     = { to = "lb", from = "0.0.0.0/0", ports = [443, 443] }
    lb_http      = { to = "lb", from = "0.0.0.0/0", ports = [80, 80] }
  }
}

resource "oci_core_network_security_group" "lab" {
  for_each = toset(["api", "nodes", "pods", "lb"])

  compartment_id = local.dir.compartment_ocid
  vcn_id         = local.dir.vcn_id
  display_name   = "openclaw-oke-${each.key}"
  freeform_tags  = local.dir.tags
}

resource "oci_core_network_security_group_security_rule" "lab" {
  for_each = local.firewall

  network_security_group_id = (
    oci_core_network_security_group.lab[each.value.to].id
  )
  description = each.key
  direction   = "INGRESS"
  protocol    = each.value.ports == null ? "all" : "6"
  source      = lookup(local.dir.cidrs, each.value.from, each.value.from)

  dynamic "tcp_options" {
    for_each = each.value.ports == null ? [] : [each.value.ports]
    content {
      destination_port_range {
        min = tcp_options.value[0]
        max = tcp_options.value[1]
      }
    }
  }
}
