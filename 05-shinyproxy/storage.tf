# ==============================================================================
# storage.tf - the file share, as the cluster sees it
# ------------------------------------------------------------------------------
# One volume, claimed once. Every session mounts the claim twice (see the pod
# patches in application.yml):
#   home/     -> /home
#   the root  -> /nfs
#
# Retain: removing the volume never touches the files.
# ==============================================================================

# Only a label that pairs the claim with this volume; no such class exists. Left
# empty, OKE fills in its default class and the two never match.
locals {
  nfs_class = "openclaw-nfs"
}

resource "kubernetes_persistent_volume_v1" "nfs" {
  metadata {
    name = "openclaw-oke-nfs"
  }

  spec {
    # Kubernetes wants a size. The share grows on its own and is billed by use.
    capacity                         = { storage = "1Ti" }
    access_modes                     = ["ReadWriteMany"]
    persistent_volume_reclaim_policy = "Retain"
    storage_class_name               = local.nfs_class

    mount_options = ["hard", "actimeo=30"]

    persistent_volume_source {
      csi {
        driver        = "fss.csi.oraclecloud.com"
        volume_handle = local.storage.nfs_handle
      }
    }
  }
}

# The pod patches in application.yml use the name "nfs".
resource "kubernetes_persistent_volume_claim_v1" "nfs" {
  metadata {
    name      = "nfs"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }

  spec {
    access_modes       = ["ReadWriteMany"]
    storage_class_name = local.nfs_class
    volume_name        = kubernetes_persistent_volume_v1.nfs.metadata[0].name

    resources {
      requests = { storage = "1Ti" }
    }
  }
}
