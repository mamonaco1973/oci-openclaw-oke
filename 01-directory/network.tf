# ==============================================================================
# network.tf - the VCN
# ------------------------------------------------------------------------------
#   ad       10.0.0.0/25    private  the domain controller
#   lb       10.0.1.0/24    public   the load balancer
#   nodes    10.0.2.0/24    private  cluster servers
#   api      10.0.3.0/28    public   the Kubernetes API
#   storage  10.0.4.0/28    private  the file share's address
#   pods     10.0.32.0/19   private  every pod gets an address here
#
# The load balancer and the Kubernetes API are the only ways in. Outbound
# traffic leaves through the NAT gateway.
#
# The security list lets nothing in. Network security groups say who may
# connect to what (04-oke/firewall.tf, 02-storage).
# ==============================================================================

locals {
  private_subnets = {
    ad      = "10.0.0.0/25"
    nodes   = "10.0.2.0/24"
    storage = "10.0.4.0/28"
    pods    = "10.0.32.0/19"
  }
  public_subnets = {
    lb  = "10.0.1.0/24"
    api = "10.0.3.0/28"
  }
}

resource "oci_core_vcn" "lab" {
  compartment_id = var.compartment_ocid
  cidr_blocks    = ["10.0.0.0/16"]
  display_name   = "openclaw-oke-vcn"
  dns_label      = "openclaw"
  freeform_tags  = local.tags
}

resource "oci_core_internet_gateway" "lab" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "openclaw-oke-igw"
  freeform_tags  = local.tags
}

resource "oci_core_nat_gateway" "lab" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "openclaw-oke-nat"
  freeform_tags  = local.tags
}

# Oracle's own services, the image registry included, without the NAT gateway.
data "oci_core_services" "all" {
  filter {
    name   = "name"
    values = ["All .* Services In Oracle Services Network"]
    regex  = true
  }
}

resource "oci_core_service_gateway" "lab" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "openclaw-oke-services"
  freeform_tags  = local.tags

  services {
    service_id = data.oci_core_services.all.services[0].id
  }
}

resource "oci_core_route_table" "public" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "openclaw-oke-public"
  freeform_tags  = local.tags

  route_rules {
    destination       = "0.0.0.0/0"
    network_entity_id = oci_core_internet_gateway.lab.id
  }
}

resource "oci_core_route_table" "private" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "openclaw-oke-private"
  freeform_tags  = local.tags

  route_rules {
    destination       = "0.0.0.0/0"
    network_entity_id = oci_core_nat_gateway.lab.id
  }

  route_rules {
    destination       = data.oci_core_services.all.services[0].cidr_block
    destination_type  = "SERVICE_CIDR_BLOCK"
    network_entity_id = oci_core_service_gateway.lab.id
  }
}

resource "oci_core_security_list" "lab" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.lab.id
  display_name   = "openclaw-oke-base"
  freeform_tags  = local.tags

  # "Packet too big" messages. Without them, large transfers can stall.
  ingress_security_rules {
    protocol = "1"
    source   = "0.0.0.0/0"
    icmp_options {
      type = 3
      code = 4
    }
  }

  egress_security_rules {
    protocol    = "all"
    destination = "0.0.0.0/0"
  }
}

resource "oci_core_subnet" "private" {
  for_each = local.private_subnets

  compartment_id             = var.compartment_ocid
  vcn_id                     = oci_core_vcn.lab.id
  cidr_block                 = each.value
  display_name               = "openclaw-oke-${each.key}"
  dns_label                  = each.key
  route_table_id             = oci_core_route_table.private.id
  security_list_ids          = [oci_core_security_list.lab.id]
  prohibit_public_ip_on_vnic = true
  freeform_tags              = local.tags
}

resource "oci_core_subnet" "public" {
  for_each = local.public_subnets

  compartment_id    = var.compartment_ocid
  vcn_id            = oci_core_vcn.lab.id
  cidr_block        = each.value
  display_name      = "openclaw-oke-${each.key}"
  dns_label         = each.key
  route_table_id    = oci_core_route_table.public.id
  security_list_ids = [oci_core_security_list.lab.id]
  freeform_tags     = local.tags
}
