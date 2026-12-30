# ==============================================================================
# FILE: variables.tf
# ==============================================================================
#
# Purpose:
#   Define input variables for LDAP lookups, the image tag to run and the
#   models to offer.
#
# ==============================================================================


# ==============================================================================
# SECTION: LDAP Naming
# ==============================================================================

# Domain root DN; ShinyProxy and session containers search beneath it.
variable "base_dn" {
  description = "LDAP base distinguished name of the domain"
  type        = string
  default     = "DC=openclaw,DC=mikecloud,DC=com"
}

# Container under which the mini-AD module creates users and groups.
variable "user_base_dn" {
  description = "LDAP user base distinguished name"
  type        = string
  default     = "CN=Users,DC=openclaw,DC=mikecloud,DC=com"
}


# ==============================================================================
# SECTION: Image Tag
# ==============================================================================

# Tag apply.sh pushes every image under. Changing it restarts ShinyProxy
# and points new sessions at the new session images.
variable "image_tag" {
  description = "Tag of the ShinyProxy and session images"
  type        = string
  default     = "latest"
}


# ==============================================================================
# SECTION: Models
# ==============================================================================

# apply.sh fills these from genai-config.sh, the one place to edit them.
variable "models" {
  description = "Models offered to OpenClaw"
  type = list(object({
    alias   = string
    model   = string
    display = string

    max_tokens       = number
    native_streaming = bool
  }))
}

variable "primary_alias" {
  description = "Alias of the model agents start with"
  type        = string

  validation {
    condition     = contains(var.models[*].alias, var.primary_alias)
    error_message = "primary_alias must be one of the aliases in models."
  }
}

variable "genai_region" {
  description = "Region the models are called in"
  type        = string
}
