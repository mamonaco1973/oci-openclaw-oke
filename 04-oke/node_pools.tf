# ==============================================================================
# node_pools.tf - a server for the lab itself, and servers for sessions
# ------------------------------------------------------------------------------
#   system    always one, for ShinyProxy, LiteLLM and the cluster's services
#   sessions  one always, two when the first is full
#
# A new server takes about six minutes to show its first session: Oracle builds
# it, then it downloads a 3.3 GB image. One stays on so nobody waits for that.
# The autoscaler adds a second when needed and removes it about ten minutes
# after its last session ends. Two hold about six OpenClaw sessions.
#
# One OCPU is two vCPUs.
# ==============================================================================

locals {
  session_taint = "shinyproxy/session=true:NoSchedule"

  node_pools = {
    system = { ocpus = 2, memory = 16, size = 1, kubelet_args = "" }
    sessions = {
      ocpus  = 4
      memory = 32
      size   = 1
      # Keeps everything but sessions off these servers. The session pod patches
      # in application.yml tolerate it.
      kubelet_args = "--register-with-taints=${local.session_taint}"
    }
  }

  # Oracle's newest server image for this Kubernetes version.
  images = {
    for source in data.oci_containerengine_node_pool_option.lab.sources :
    source.source_name => source.image_id
    if can(regex("^Oracle-Linux-8\\.[0-9]+-20.*-OKE-${trimprefix(
    local.kubernetes_version, "v")}-", source.source_name))
  }
  image_id = local.images[reverse(sort(keys(local.images)))[0]]
}

data "oci_containerengine_node_pool_option" "lab" {
  node_pool_option_id = "all"
  compartment_id      = local.dir.compartment_ocid
}

resource "oci_containerengine_node_pool" "lab" {
  for_each = local.node_pools

  cluster_id         = oci_containerengine_cluster.lab.id
  compartment_id     = local.dir.compartment_ocid
  name               = each.key
  kubernetes_version = local.kubernetes_version
  node_shape         = "VM.Standard.E4.Flex"
  freeform_tags      = local.dir.tags

  node_shape_config {
    ocpus         = each.value.ocpus
    memory_in_gbs = each.value.memory
  }

  node_source_details {
    source_type             = "IMAGE"
    image_id                = local.image_id
    boot_volume_size_in_gbs = 100
  }

  initial_node_labels {
    key   = "openclaw/pool"
    value = each.key
  }

  # The autoscaler reads kubelet-extra-args to learn a new server's taints.
  node_metadata = {
    kubelet-extra-args = each.value.kubelet_args
    user_data = base64encode(templatefile("${path.module}/scripts/node.sh", {
      kubelet_args = each.value.kubelet_args
    }))
  }

  node_config_details {
    size          = each.value.size
    nsg_ids       = [oci_core_network_security_group.lab["nodes"].id]
    freeform_tags = local.dir.tags

    placement_configs {
      availability_domain = local.storage.availability_domain
      subnet_id           = local.dir.subnet_ids["nodes"]
    }

    node_pool_pod_network_option_details {
      cni_type          = "OCI_VCN_IP_NATIVE"
      max_pods_per_node = 31
      pod_subnet_ids    = [local.dir.subnet_ids["pods"]]
      pod_nsg_ids       = [oci_core_network_security_group.lab["pods"].id]
    }
  }

  # The autoscaler changes the size.
  lifecycle {
    ignore_changes = [node_config_details[0].size]
  }

  depends_on = [
    oci_identity_policy.nodes,
    oci_core_network_security_group_security_rule.lab,
  ]
}

# Oracle's build of the Kubernetes cluster autoscaler.
resource "oci_containerengine_addon" "autoscaler" {
  cluster_id                       = oci_containerengine_cluster.lab.id
  addon_name                       = "ClusterAutoscaler"
  remove_addon_resources_on_delete = true

  dynamic "configurations" {
    for_each = {
      nodes                 = "1:2:${oci_containerengine_node_pool.lab["sessions"].id}"
      authType              = "workload"
      scaleDownUnneededTime = "10m"
      maxNodeProvisionTime  = "25m"
    }
    content {
      key   = configurations.key
      value = configurations.value
    }
  }

  depends_on = [
    oci_containerengine_node_pool.lab,
    oci_identity_policy.pods,
  ]
}
