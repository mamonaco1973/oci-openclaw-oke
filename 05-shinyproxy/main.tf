# ==============================================================================
# main.tf - provider, and what earlier phases built
# ------------------------------------------------------------------------------
# A separate phase from 04 so the Kubernetes provider is set up from a cluster
# that already exists. No kubeconfig is needed.
# ==============================================================================

terraform {
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.0"
    }
  }
}

data "terraform_remote_state" "phase" {
  for_each = toset(["01-directory", "02-storage", "03-images", "04-oke"])

  backend = "local"
  config  = { path = "${path.module}/../${each.key}/terraform.tfstate" }
}

locals {
  dir     = data.terraform_remote_state.phase["01-directory"].outputs
  storage = data.terraform_remote_state.phase["02-storage"].outputs
  images  = data.terraform_remote_state.phase["03-images"].outputs
  oke     = data.terraform_remote_state.phase["04-oke"].outputs
}

# Each login lasts four minutes, so the OCI CLI is asked for a new one as
# needed.
provider "kubernetes" {
  host                   = local.oke.cluster_url
  cluster_ca_certificate = base64decode(local.oke.cluster_ca)

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = abspath("${path.module}/../cluster_token.sh")
    args        = [local.oke.cluster_id, local.dir.region]
  }
}

# ==============================================================================
# DERIVED VALUES
# ==============================================================================

locals {
  # By address, so sign-in doesn't depend on pods resolving the AD domain.
  ldap_url     = "ldap://${local.dir.dc_ip}:389"
  ldap_bind_dn = "CN=ShinyProxy Service,${var.user_base_dn}"

  web_image        = "${local.images.registry}/openclaw-web:${var.image_tag}"
  vscode_image     = "${local.images.registry}/openclaw-vscode:${var.image_tag}"
  openclaw_image   = "${local.images.registry}/openclaw-session:${var.image_tag}"
  litellm_image    = "${local.images.registry}/openclaw-litellm:${var.image_tag}"
  shinyproxy_image = "${local.images.registry}/openclaw-shinyproxy:${var.image_tag}"

  # ShinyProxy, LiteLLM and every session pod run here.
  namespace = "openclaw"

  shinyproxy_labels = { "app.kubernetes.io/name" = "shinyproxy" }
  litellm_labels    = { "app.kubernetes.io/name" = "litellm" }
}
