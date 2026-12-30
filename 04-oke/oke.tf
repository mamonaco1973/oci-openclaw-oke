# ==============================================================================
# oke.tf - the Kubernetes cluster
# ------------------------------------------------------------------------------
# One permanent server runs ShinyProxy, LiteLLM and the cluster's own services.
# Sessions have their own servers (node_pools.tf).
#
# An enhanced cluster, not a basic one: only that kind lets a pod sign in to
# Oracle Cloud as itself, which is how LiteLLM works without a key.
#
# Each pod gets its own address in the VCN. Calico, which apply.sh installs
# (calico/), enforces the network policies that keep sessions apart.
# ==============================================================================

locals {
  kubernetes_version = "v1.36.6"
}

resource "oci_containerengine_cluster" "lab" {
  compartment_id     = local.dir.compartment_ocid
  vcn_id             = local.dir.vcn_id
  name               = "openclaw-oke"
  kubernetes_version = local.kubernetes_version
  type               = "ENHANCED_CLUSTER"
  freeform_tags      = local.dir.tags

  cluster_pod_network_options {
    cni_type = "OCI_VCN_IP_NATIVE"
  }

  endpoint_config {
    subnet_id            = local.dir.subnet_ids["api"]
    is_public_ip_enabled = true
    nsg_ids              = [oci_core_network_security_group.lab["api"].id]
  }

  options {
    service_lb_subnet_ids = [local.dir.subnet_ids["lb"]]

    kubernetes_network_config {
      services_cidr = "10.96.0.0/16"
    }
  }
}

data "oci_containerengine_cluster_kube_config" "lab" {
  cluster_id = oci_containerengine_cluster.lab.id
}

locals {
  kubeconfig = yamldecode(
    data.oci_containerengine_cluster_kube_config.lab.content
  ).clusters[0].cluster
}

output "cluster_id" { value = oci_containerengine_cluster.lab.id }
output "cluster_url" { value = local.kubeconfig.server }
output "cluster_ca" { value = local.kubeconfig["certificate-authority-data"] }
