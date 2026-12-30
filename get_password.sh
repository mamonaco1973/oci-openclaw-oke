#!/bin/bash
# ==============================================================================
# get_password.sh - print the application URL and the lab logins
# ------------------------------------------------------------------------------
# Usage:
#   ./get_password.sh            print the URL and every user's password
#   ./get_password.sh <user>     print only that user's password
#
# Users:
#   edavis, akumar    the demo users
#   jsmith, rpatel    also see ShinyProxy's admin page; validate.sh signs in
#                     as them and restarts any session they have open
#   admin             AD "Admin" domain admin; cannot use the web page
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

USERS=(edavis akumar jsmith rpatel admin)

# Phase 01's Terraform state has the passwords; phase 04's has the address.
passwords=$(terraform -chdir=01-directory output -json passwords 2> /dev/null) \
  || passwords="{}"
password_for() {
  jq -r --arg u "$1" '.[$u] // "(not found)"' <<< "${passwords}"
}

if [[ $# -eq 0 ]]; then
  host=$(terraform -chdir=04-oke output -raw public_host 2> /dev/null) \
    || host=""
  printf "%-8s %s\n\n" "URL" "${host:+https://}${host:-(not found)}"
  for user in "${USERS[@]}"; do
    printf "%-8s %s\n" "${user}" "$(password_for "${user}")"
  done
  exit 0
fi

user="$1"
if [[ " ${USERS[*]} " != *" ${user} "* ]]; then
  echo "ERROR: Unknown user '${user}'. Known users: ${USERS[*]}" >&2
  exit 1
fi

password_for "${user}"
