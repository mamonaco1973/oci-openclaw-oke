# ==============================================================================
# FILE: shinyproxy.tf
# ==============================================================================
#
# Purpose:
#   The ShinyProxy namespace, its permissions, and ShinyProxy itself.
#   The public entrance is in service.tf.
#
# Session Pods:
#   Not defined here. ShinyProxy creates a pod per session (sp-pod-<proxy
#   id>-0) in this namespace through the Kubernetes API, and deletes it when
#   the session ends. Their shape comes from the specs in
#   03-images/shinyproxy/application.yml.
#
# Design Notes:
#   - One ShinyProxy pod. ShinyProxy holds session state in memory: a
#     restart stops every session, which ShinyProxy does deliberately on
#     shutdown rather than orphan pods. Running two would need Redis
#     (proxy.store-mode: Redis).
#   - Recreate strategy, so the old ShinyProxy is gone before the new one
#     starts - two instances must never manage the same sessions at once.
#   - It runs on the permanent node, which the autoscaler never removes.
#
# ==============================================================================

resource "kubernetes_namespace_v1" "shinyproxy" {
  metadata {
    name = local.namespace
  }
}


# ==============================================================================
# SECTION: LDAP Bind Password
# ==============================================================================

# Read by ShinyProxy for its own LDAP searches, and handed to each session
# pod by reference (secretKeyRef in application.yml) - ShinyProxy never
# copies the value into a pod spec.
resource "kubernetes_secret_v1" "ldap_bind" {
  metadata {
    name      = "ldap-bind"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }

  data = {
    password = local.dir.passwords["shinyproxy"]
  }
}


# ==============================================================================
# SECTION: ShinyProxy Permissions
# ==============================================================================

# Namespace-scoped: ShinyProxy can manage pods here and nowhere else.
resource "kubernetes_service_account_v1" "shinyproxy" {
  metadata {
    name      = "shinyproxy"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }
}

# ShinyProxy makes this service itself if it is missing, and reuses it if not.
# Made here because it checks and creates in two steps: when the first two
# users on a new cluster start at the same moment, one session fails.
resource "kubernetes_service_v1" "sessions" {
  metadata {
    name      = "sp-headless-service"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }

  spec {
    cluster_ip = "None"
    selector   = { "openanalytics.eu/sp-headless-service" = "true" }
  }
}

resource "kubernetes_role_v1" "shinyproxy" {
  metadata {
    name      = "shinyproxy"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }

  # Session pods: create, watch until ready, delete.
  rule {
    api_groups = [""]
    resources  = ["pods"]
    verbs      = ["get", "list", "watch", "create", "delete", "patch"]
  }

  rule {
    api_groups = [""]
    resources  = ["pods/log"]
    verbs      = ["get"]
  }

  # The headless service ShinyProxy keeps for its session pods.
  rule {
    api_groups = [""]
    resources  = ["services"]
    verbs      = ["get", "list", "create", "delete"]
  }

  # Read to report why a pod failed to start.
  rule {
    api_groups = [""]
    resources  = ["events"]
    verbs      = ["get", "list", "watch"]
  }
}

resource "kubernetes_role_binding_v1" "shinyproxy" {
  metadata {
    name      = "shinyproxy"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role_v1.shinyproxy.metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account_v1.shinyproxy.metadata[0].name
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }
}


# ==============================================================================
# SECTION: ShinyProxy Deployment
# ==============================================================================

resource "kubernetes_deployment_v1" "shinyproxy" {
  metadata {
    name      = "shinyproxy"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
    labels    = local.shinyproxy_labels
  }

  spec {
    replicas = 1

    strategy {
      type = "Recreate"
    }

    selector {
      match_labels = local.shinyproxy_labels
    }

    template {
      metadata {
        labels = local.shinyproxy_labels
      }

      spec {
        service_account_name = kubernetes_service_account_v1.shinyproxy.metadata[0].name

        node_selector = {
          "openclaw/pool" = "system"
        }

        # ShinyProxy deletes every session pod on shutdown; allow it the time.
        termination_grace_period_seconds = 120

        container {
          name  = "shinyproxy"
          image = local.shinyproxy_image

          port {
            name           = "http"
            container_port = 8080
          }

          port {
            name           = "management"
            container_port = 9090
          }

          # Resolved into application.yml's ${...} placeholders by Spring.
          env {
            name  = "SESSION_NAMESPACE"
            value = kubernetes_namespace_v1.shinyproxy.metadata[0].name
          }
          env {
            name  = "VSCODE_IMAGE"
            value = local.vscode_image
          }
          env {
            name  = "WEB_IMAGE"
            value = local.web_image
          }
          env {
            name  = "OPENCLAW_IMAGE"
            value = local.openclaw_image
          }
          env {
            name  = "PUBLIC_ORIGIN"
            value = "https://${local.oke.public_host}"
          }
          env {
            name  = "LITELLM_URL"
            value = local.litellm_url
          }
          env {
            name  = "MODELS_B64"
            value = base64encode(jsonencode(var.models))
          }
          env {
            name  = "PRIMARY_ALIAS"
            value = var.primary_alias
          }
          env {
            name  = "LDAP_URL"
            value = local.ldap_url
          }
          env {
            name  = "LDAP_BASE_DN"
            value = var.base_dn
          }
          env {
            name  = "LDAP_BIND_DN"
            value = local.ldap_bind_dn
          }
          env {
            name = "LDAP_BIND_PASSWORD"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.ldap_bind.metadata[0].name
                key  = "password"
              }
            }
          }

          resources {
            requests = {
              cpu    = "1"
              memory = "2Gi"
            }
            limits = {
              memory = "2Gi"
            }
          }

          readiness_probe {
            http_get {
              path = "/actuator/health"
              port = "management"
            }
            period_seconds    = 10
            failure_threshold = 3
          }

          # Spring Boot plus LDAP and Kubernetes client start-up takes a
          # while; a restart signs everyone out, so be slow to give up.
          liveness_probe {
            http_get {
              path = "/actuator/health"
              port = "management"
            }
            initial_delay_seconds = 180
            period_seconds        = 20
            failure_threshold     = 6
          }
        }
      }
    }
  }

  # Session pods mount the claim and are policed by the policies; both must
  # exist before ShinyProxy can start one.
  depends_on = [
    kubernetes_role_binding_v1.shinyproxy,
    kubernetes_persistent_volume_claim_v1.nfs,
    kubernetes_network_policy_v1.sessions,
    kubernetes_job_v1.nfs_setup,
    kubernetes_service_v1.sessions,
    kubernetes_deployment_v1.litellm,
  ]
}

output "namespace" {
  value = kubernetes_namespace_v1.shinyproxy.metadata[0].name
}
