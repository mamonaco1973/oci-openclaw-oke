# ==============================================================================
# accounts.tf - lab passwords
# ------------------------------------------------------------------------------
# Kept in Terraform's state file, which is git-ignored; get_password.sh reads
# them. There is no OCI Vault: a deleted vault lingers for at least a week and
# blocks the next build.
#
# Users get a word and a number, easy to type in a demo. The accounts nobody
# types get random ones.
# ==============================================================================

locals {
  word_users = toset(["jsmith", "edavis", "rpatel", "akumar"])

  memorable_words = [
    "bright", "simple", "orange", "window", "little", "people", "friend",
    "yellow", "animal", "family", "circle", "moment", "summer", "button",
    "planet", "rocket", "silver", "forest", "stream", "butter", "castle",
    "wonder", "gentle", "driver", "coffee"
  ]

  passwords = {
    for user in local.word_users :
    user => format("%s-%d", random_shuffle.word[user].result[0],
    random_integer.num[user].result)
  }
}

resource "random_shuffle" "word" {
  for_each     = local.word_users
  input        = local.memorable_words
  result_count = 1
}

resource "random_integer" "num" {
  for_each = local.word_users
  min      = 100000
  max      = 999999
}

# admin is the domain admin, and shinyproxy looks users up over LDAP.
resource "random_password" "service" {
  for_each         = toset(["admin", "shinyproxy"])
  length           = 24
  override_special = "_."
  min_upper        = 1
  min_lower        = 1
  min_numeric      = 1
  min_special      = 1
}
