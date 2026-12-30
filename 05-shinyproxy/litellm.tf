# ==============================================================================
# litellm.tf - the shared model proxy
# ------------------------------------------------------------------------------
# The only pod that can call OCI Generative AI. It signs in as itself
# (litellm/oci_signin.py), so there is no Oracle key. Sessions reach it by name
# with a key that is worth nothing outside this cluster.
# ==============================================================================

locals {
  litellm_url = "http://litellm.${local.namespace}.svc.cluster.local:4000"

  litellm_config = yamlencode({
    model_list = [for m in var.models : {
      model_name = m.alias
      litellm_params = {
        model              = "oci/${m.model}"
        oci_region         = var.genai_region
        oci_compartment_id = local.dir.compartment_ocid
      }
      # false: wait for the whole reply. See genai-config.sh.
      model_info = { supports_native_streaming = m.native_streaming }
    }]
    litellm_settings = {
      # OpenClaw sends parameters some models reject; this trims them instead
      # of failing the request.
      drop_params = true
      callbacks   = ["oci_signin.sign_in"]
    }
  })

  # LiteLLM looks for the sign-in code beside its settings.
  litellm_files = {
    "config.yaml"   = local.litellm_config
    "oci_signin.py" = file("${path.module}/litellm/oci_signin.py")
  }
}

resource "random_password" "litellm_key" {
  length  = 40
  special = false
}

resource "kubernetes_secret_v1" "litellm_key" {
  metadata {
    name      = "litellm-key"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }

  # LiteLLM insists that its key starts with "sk-".
  data = { key = "sk-${random_password.litellm_key.result}" }
}

resource "kubernetes_config_map_v1" "litellm" {
  metadata {
    name      = "litellm"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }

  data = local.litellm_files
}

# Phase 04 lets this name call the models.
resource "kubernetes_service_account_v1" "litellm" {
  metadata {
    name      = "litellm"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }
}

resource "kubernetes_deployment_v1" "litellm" {
  metadata {
    name      = "litellm"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
    labels    = local.litellm_labels
  }

  spec {
    replicas = 1

    selector {
      match_labels = local.litellm_labels
    }

    template {
      metadata {
        labels = local.litellm_labels

        annotations = {
          # New settings restart LiteLLM, which reads them only at start.
          "openclaw/config-hash" = sha256(jsonencode(local.litellm_files))
        }
      }

      spec {
        service_account_name = kubernetes_service_account_v1.litellm.metadata[0].name

        node_selector = {
          "openclaw/pool" = "system"
        }

        container {
          name  = "litellm"
          image = local.litellm_image

          port {
            container_port = 4000
          }

          env {
            name = "LITELLM_MASTER_KEY"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.litellm_key.metadata[0].name
                key  = "key"
              }
            }
          }

          volume_mount {
            name       = "config"
            mount_path = "/etc/litellm"
            read_only  = true
          }

          resources {
            requests = {
              cpu    = "500m"
              memory = "2Gi"
            }
            limits = {
              memory = "2Gi"
            }
          }

          # Run inside the pod, so the network policy needs no exception.
          readiness_probe {
            exec {
              command = ["python", "-c", join("", [
                "import urllib.request as u;",
                "u.urlopen('http://127.0.0.1:4000/health/liveliness',timeout=4)",
              ])]
            }
            initial_delay_seconds = 10
            period_seconds        = 10
            timeout_seconds       = 8
          }
        }

        volume {
          name = "config"
          config_map {
            name = kubernetes_config_map_v1.litellm.metadata[0].name
          }
        }
      }
    }
  }
}

resource "kubernetes_service_v1" "litellm" {
  metadata {
    name      = "litellm"
    namespace = kubernetes_namespace_v1.shinyproxy.metadata[0].name
  }

  spec {
    selector = local.litellm_labels

    port {
      port        = 4000
      target_port = 4000
    }
  }
}
