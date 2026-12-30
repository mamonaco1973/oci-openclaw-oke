# ==============================================================================
# network_policy.tf - who may connect to whom, inside the cluster
# ------------------------------------------------------------------------------
#   - Sessions accept port 8080 from ShinyProxy only. The apps trust whoever
#     connects, because ShinyProxy has already signed the user in. This is what
#     makes that safe. Do not widen it.
#   - Sessions can't reach the metadata address, so neither a user nor their
#     agent can get Oracle credentials. Nor can they reach anything else in the
#     VCN but the domain controller: not the servers, the file share or the
#     Kubernetes API.
#   - LiteLLM accepts its port from sessions only.
#   - ShinyProxy accepts its ports from the load balancer only.
#
# Calico enforces these (04-oke/calico). A new server needs a few seconds to
# start doing so, and session-identity.sh waits for it.
# ==============================================================================

resource "kubernetes_network_policy_v1" "sessions" {
  metadata {
    name      = "app-sessions"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }

  spec {
    # ShinyProxy labels every pod it launches with this.
    pod_selector {
      match_labels = {
        "openanalytics.eu/sp-proxied-app" = "true"
      }
    }

    policy_types = ["Ingress", "Egress"]

    ingress {
      from {
        pod_selector {
          match_labels = local.shinyproxy_labels
        }
      }

      ports {
        port     = "8080"
        protocol = "TCP"
      }
    }

    # The internet, through the NAT gateway. The VCN and the metadata address
    # are left out. The server mounts the file share for the session; a program
    # that talked to it directly could claim to be any user.
    egress {
      to {
        ip_block {
          cidr   = "0.0.0.0/0"
          except = ["10.0.0.0/16", "10.96.0.0/16", "169.254.0.0/16"]
        }
      }
    }

    # LDAP on the domain controller.
    egress {
      to {
        ip_block {
          cidr = "${local.dir.dc_ip}/32"
        }
      }

      ports {
        port     = "389"
        protocol = "TCP"
      }
    }

    egress {
      to {
        pod_selector {
          match_labels = local.litellm_labels
        }
      }

      ports {
        port     = "4000"
        protocol = "TCP"
      }
    }

    # Name lookups.
    egress {
      to {
        namespace_selector {
          match_labels = { "kubernetes.io/metadata.name" = "kube-system" }
        }
        pod_selector {
          match_labels = { "k8s-app" = "kube-dns" }
        }
      }

      ports {
        port     = "53"
        protocol = "UDP"
      }

      ports {
        port     = "53"
        protocol = "TCP"
      }
    }
  }
}

resource "kubernetes_network_policy_v1" "shinyproxy" {
  metadata {
    name      = "shinyproxy"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }

  spec {
    pod_selector {
      match_labels = local.shinyproxy_labels
    }

    # It may connect to anything: the Kubernetes API, LDAP and the sessions.
    policy_types = ["Ingress"]

    ingress {
      from {
        ip_block {
          cidr = local.dir.cidrs["lb"]
        }
      }

      ports {
        port     = "8080"
        protocol = "TCP"
      }

      ports {
        port     = "9090"
        protocol = "TCP"
      }
    }
  }
}

resource "kubernetes_network_policy_v1" "litellm" {
  metadata {
    name      = "litellm"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }

  spec {
    pod_selector {
      match_labels = local.litellm_labels
    }

    # It may connect to anything: the models and the cluster's
    # sign-in service.
    policy_types = ["Ingress"]

    ingress {
      from {
        pod_selector {
          match_labels = {
            "openanalytics.eu/sp-proxied-app" = "true"
          }
        }
      }

      ports {
        port     = "4000"
        protocol = "TCP"
      }
    }
  }
}
