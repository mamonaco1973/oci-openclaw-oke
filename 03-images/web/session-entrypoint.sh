#!/bin/bash
# ==============================================================================
# session-entrypoint.sh - Become the AD user, then serve their home folder
# ------------------------------------------------------------------------------
# Runs as root inside the session pod. session-identity.sh (shared with the
# other apps) resolves the AD user; Apache then runs entirely as that user.
#
# There is no sign-in here. That is safe only because the network policy lets
# nothing but ShinyProxy connect to this pod.
# ==============================================================================

set -euo pipefail

source /usr/local/lib/session/session-identity.sh

BASE_PATH="${SHINYPROXY_PUBLIC_PATH:-/}"
BASE_PATH="${BASE_PATH%/}"
[[ "$BASE_PATH" =~ ^(/[A-Za-z0-9_-]+)+$ ]] \
  || die "unexpected public path '$BASE_PATH'"
[[ "${PUBLIC_ORIGIN:-}" =~ ^https?://[A-Za-z0-9.:-]+$ ]] \
  || die "unexpected public origin '${PUBLIC_ORIGIN:-}'"

RUN_DIR=/run/session-web
install -d -m 0700 -o "$USER_UID" -g "$USER_GID" "$RUN_DIR"

log "serving $HOME_DIR at $BASE_PATH"
exec setpriv --reuid="$USER_UID" --regid="$USER_GID" --init-groups \
  env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LANG=C.UTF-8 \
    WEB_HOME="$HOME_DIR" BASE_PATH="$BASE_PATH" RUN_DIR="$RUN_DIR" \
    PUBLIC_ORIGIN="$PUBLIC_ORIGIN" \
  /usr/sbin/apache2 -f /etc/session-web/httpd.conf -DFOREGROUND
