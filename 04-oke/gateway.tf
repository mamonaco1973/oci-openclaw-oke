# ==============================================================================
# gateway.tf - the public HTTPS entrance
# ------------------------------------------------------------------------------
# The load balancer sends to a fixed port on the permanent server, which passes
# the traffic to ShinyProxy. It is built here, ahead of ShinyProxy, which has to
# know its public address before it starts.
#
# If the permanent server is ever replaced, run apply.sh again to point the
# load balancer at the new one.
# ==============================================================================

locals {
  # The ports ShinyProxy's service opens on the server (05-shinyproxy).
  app_port    = 30080
  health_port = 30090

  public_host = (
    oci_load_balancer_load_balancer.lab.ip_address_details[0].ip_address
  )
}

resource "oci_load_balancer_load_balancer" "lab" {
  compartment_id             = local.dir.compartment_ocid
  display_name               = "openclaw-oke-gateway"
  shape                      = "flexible"
  subnet_ids                 = [local.dir.subnet_ids["lb"]]
  network_security_group_ids = [oci_core_network_security_group.lab["lb"].id]
  freeform_tags              = local.dir.tags

  shape_details {
    minimum_bandwidth_in_mbps = 10
    maximum_bandwidth_in_mbps = 100
  }
}

resource "oci_load_balancer_backend_set" "lab" {
  name             = "shinyproxy"
  load_balancer_id = oci_load_balancer_load_balancer.lab.id
  policy           = "ROUND_ROBIN"

  health_checker {
    protocol          = "HTTP"
    port              = local.health_port
    url_path          = "/actuator/health"
    return_code       = 200
    interval_ms       = 5000
    timeout_in_millis = 3000
    retries           = 3
  }
}

resource "oci_load_balancer_backend" "lab" {
  load_balancer_id = oci_load_balancer_load_balancer.lab.id
  backendset_name  = oci_load_balancer_backend_set.lab.name
  ip_address       = oci_containerengine_node_pool.lab["system"].nodes[0].private_ip
  port             = local.app_port
}

# ==============================================================================
# HTTPS
# ==============================================================================

resource "tls_private_key" "gateway" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

# Self-signed, so the browser warns once.
resource "tls_self_signed_cert" "gateway" {
  private_key_pem       = tls_private_key.gateway.private_key_pem
  validity_period_hours = 8760
  ip_addresses          = [local.public_host]
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth"]

  subject {
    common_name = local.public_host
  }
}

resource "oci_load_balancer_certificate" "gateway" {
  load_balancer_id = oci_load_balancer_load_balancer.lab.id
  certificate_name = join("-", ["openclaw",
  substr(sha1(tls_self_signed_cert.gateway.cert_pem), 0, 8)])
  public_certificate = tls_self_signed_cert.gateway.cert_pem
  private_key        = tls_private_key.gateway.private_key_pem

  # The one in use can't be deleted, so a new one has to come first.
  lifecycle {
    create_before_destroy = true
  }
}

resource "oci_load_balancer_listener" "https" {
  name                     = "https"
  load_balancer_id         = oci_load_balancer_load_balancer.lab.id
  default_backend_set_name = oci_load_balancer_backend_set.lab.name
  port                     = 443
  protocol                 = "HTTP"

  ssl_configuration {
    certificate_name        = oci_load_balancer_certificate.gateway.certificate_name
    verify_peer_certificate = false
    protocols               = ["TLSv1.2", "TLSv1.3"]
  }

  # A chat is one long connection, closed after this long with nothing sent.
  # The page sends something every ten seconds.
  connection_configuration {
    idle_timeout_in_seconds = 3600
  }
}

resource "oci_load_balancer_rule_set" "to_https" {
  name             = "to_https"
  load_balancer_id = oci_load_balancer_load_balancer.lab.id

  items {
    action        = "REDIRECT"
    response_code = 301

    conditions {
      attribute_name  = "PATH"
      attribute_value = "/"
      operator        = "FORCE_LONGEST_PREFIX_MATCH"
    }

    redirect_uri {
      protocol = "HTTPS"
      port     = 443
    }
  }
}

resource "oci_load_balancer_listener" "http" {
  name                     = "http"
  load_balancer_id         = oci_load_balancer_load_balancer.lab.id
  default_backend_set_name = oci_load_balancer_backend_set.lab.name
  port                     = 80
  protocol                 = "HTTP"
  rule_set_names           = [oci_load_balancer_rule_set.to_https.name]
}

output "public_host" { value = local.public_host }
output "app_port" { value = local.app_port }
output "health_port" { value = local.health_port }
