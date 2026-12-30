# ==============================================================================
# service.tf - how the load balancer reaches ShinyProxy
# ------------------------------------------------------------------------------
# Two fixed ports on the permanent server, one for the app and one for its
# health check. The load balancer is in 04-oke/gateway.tf.
#
# "Local" keeps the load balancer's own address on the traffic, which is how the
# network policy knows it.
# ==============================================================================

resource "kubernetes_service_v1" "shinyproxy" {
  metadata {
    name      = "shinyproxy"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }

  spec {
    type                    = "NodePort"
    external_traffic_policy = "Local"
    selector                = local.shinyproxy_labels

    port {
      name        = "http"
      port        = 8080
      target_port = "http"
      node_port   = local.oke.app_port
    }

    port {
      name        = "management"
      port        = 9090
      target_port = "management"
      node_port   = local.oke.health_port
    }
  }
}
