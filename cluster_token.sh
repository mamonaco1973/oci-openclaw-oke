#!/usr/bin/env bash
# ==============================================================================
# cluster_token.sh - sign in to the cluster (kubectl and Terraform run this)
# ------------------------------------------------------------------------------
#   cluster_token.sh <cluster OCID> <region>
#
# The usual "oci ce cluster generate-token" signs with the API key, and the
# cluster can answer that with "You must be logged in to the server", even for
# an administrator. It accepts a session token for the same user, which the OCI
# CLI makes from the API key without a browser.
#
# A session lasts an hour. This keeps one in ~/.cache/openclaw-oke and replaces
# it after 45 minutes. ~/.oci/config is only read.
# ==============================================================================

set -euo pipefail

export OCI_CLI_SUPPRESS_FILE_PERMISSIONS_WARNING=True
cache="${XDG_CACHE_HOME:-${HOME}/.cache}/openclaw-oke"
umask 077
mkdir -p "${cache}"

# "current" names the session in use. Several kubectl commands can run at once,
# so a new session is finished before its name goes in.
if [[ -z "$(find "${cache}/current" -mmin -45 2> /dev/null)" ]]; then
  session=$(mktemp -d "${cache}/session.XXXXXX")
  cp "${HOME}/.oci/config" "${session}/config"
  oci session authenticate --no-browser --profile-name session \
    --config-location "${session}/config" --region "$2" \
    --session-expiration-in-minutes 60 < /dev/null > /dev/null 2>&1 || {
    echo "ERROR: Oracle Cloud refused to start a session." >&2
    exit 1
  }
  echo "${session}" > "${session}/name"
  mv "${session}/name" "${cache}/current"
  find "${cache}" -maxdepth 1 -name 'session.*' -mmin +90 -exec rm -rf {} +
fi

exec oci --config-file "$(cat "${cache}/current")/config" --profile session \
  --auth security_token ce cluster generate-token --cluster-id "$1" \
  --region "$2"
