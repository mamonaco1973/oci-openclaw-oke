# ==============================================================================
# iam.tf - what the cluster may do in Oracle Cloud
# ------------------------------------------------------------------------------
#   LiteLLM         call the models
#   the autoscaler  add and remove session servers
#   the servers     pull images
#
# The first two are pods that sign in as themselves. Each permission names one
# service account in this cluster, and there is no key to store.
# ==============================================================================

locals {
  scope = "in compartment id ${local.dir.compartment_ocid}"

  # "where" clause for one service account, written namespace/name.
  workload = {
    for account in ["openclaw/litellm", "kube-system/cluster-autoscaler"] :
    split("/", account)[1] => join("", [
      "where all {request.principal.type = 'workload', ",
      "request.principal.namespace = '${split("/", account)[0]}', ",
      "request.principal.service_account = '${split("/", account)[1]}', ",
      "request.principal.cluster_id = '${oci_containerengine_cluster.lab.id}'}"
    ])
  }

  autoscaler_needs = [
    "manage cluster-node-pools",
    "manage instance-family",
    "use subnets",
    "read virtual-network-family",
    "use vnics",
    "inspect compartments",
  ]
}

resource "oci_identity_policy" "pods" {
  compartment_id = local.dir.compartment_ocid
  name           = "openclaw-oke-pods"
  description    = "OpenClaw lab: LiteLLM and the cluster autoscaler"
  freeform_tags  = local.dir.tags

  statements = concat(
    [join(" ", ["Allow any-user to use generative-ai-family", local.scope,
    local.workload["litellm"]])],
    [for need in local.autoscaler_needs : join(" ", ["Allow any-user to", need,
    local.scope, local.workload["cluster-autoscaler"]])]
  )
}

# A server learns which groups it is in when it starts, so these must exist
# first (node_pools.tf waits for them).
resource "oci_identity_dynamic_group" "nodes" {
  compartment_id = local.dir.tenancy_ocid
  name           = "openclaw-oke-nodes"
  description    = "OpenClaw lab: cluster servers"
  matching_rule  = "ALL {instance.compartment.id = '${local.dir.compartment_ocid}'}"
  freeform_tags  = local.dir.tags
}

resource "oci_identity_policy" "nodes" {
  compartment_id = local.dir.compartment_ocid
  name           = "openclaw-oke-nodes"
  description    = "OpenClaw lab: cluster servers pull images"
  freeform_tags  = local.dir.tags

  statements = [join(" ", [
    "Allow dynamic-group ${oci_identity_dynamic_group.nodes.name}",
    "to read repos ${local.scope}"
  ])]
}
