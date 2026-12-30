#!/bin/bash
# ==============================================================================
# session-entrypoint.sh - Become the AD user, then run their OpenClaw
# ------------------------------------------------------------------------------
# Runs as root inside the session pod:
#   1. session-identity.sh (shared with VS Code) resolves the AD user
#   2. restore the user's chats and settings from the file share to local disk
#   3. write this session's settings and start OpenClaw as the user
#   4. start nginx once OpenClaw answers, so ShinyProxy waits until then
#   5. save the state every minute, and once more when the pod is stopped
# ==============================================================================

set -euo pipefail

source /usr/local/lib/session/session-identity.sh

LIB=/usr/local/lib/session
STATE_DIR="/var/lib/openclaw/$USERNAME"
ARCHIVE="$HOME_DIR/.local/share/openclaw/state.tar.gz"
WORKSPACE="$HOME_DIR/openclaw"
SAVE_EVERY=60

for var in PUBLIC_ORIGIN LITELLM_URL LITELLM_KEY MODELS_B64 PRIMARY_ALIAS; do
  [ -n "${!var:-}" ] || die "$var is not set"
done

# ShinyProxy's path for this session: /app_proxy/<id>/
BASE_PATH="${SHINYPROXY_PUBLIC_PATH:-/}"
BASE_PATH="${BASE_PATH%/}"
[[ "$BASE_PATH" =~ ^(/[A-Za-z0-9._-]+)+$ ]] \
  || die "unexpected public path '$BASE_PATH'"
[[ "$PUBLIC_ORIGIN" =~ ^https?://[A-Za-z0-9.:-]+$ ]] \
  || die "unexpected public origin '$PUBLIC_ORIGIN'"

# Runs a command as the user with only the variables named here, so the LDAP
# settings never reach OpenClaw or its agent.
exec_as_user() {
  exec setpriv --reuid="$USER_UID" --regid="$USER_GID" --init-groups \
    env -i HOME="$HOME_DIR" USER="$USERNAME" LOGNAME="$USERNAME" \
      SHELL=/bin/bash LANG=C.UTF-8 TZ="${TZ:-Etc/UTC}" \
      PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
      OPENCLAW_STATE_DIR="$STATE_DIR" \
      OPENCLAW_CONFIG_PATH="$STATE_DIR/openclaw.json" \
      "$@"
}
as_user() { (exec_as_user "$@"); }

# ------------------------------------------------------------------------------
# State and settings
# ------------------------------------------------------------------------------
install -d -m 0700 -o "$USER_UID" -g "$USER_GID" "$STATE_DIR"
as_user python3 "$LIB/session-state.py" restore "$STATE_DIR" "$ARCHIVE"

as_user mkdir -p "$WORKSPACE"

# Keep the agent's notes current, unless the user has made them their own. The
# second copy records what was supplied, to tell the two apart.
NOTES="$WORKSPACE/AGENTS.md"
SUPPLIED="$HOME_DIR/.local/share/openclaw/AGENTS.supplied.md"
as_user mkdir -p "${SUPPLIED%/*}"
if [ ! -e "$NOTES" ] || as_user cmp -s "$NOTES" "$SUPPLIED"; then
  as_user cp "$LIB/AGENTS.md" "$NOTES"
  as_user cp "$LIB/AGENTS.md" "$SUPPLIED"
fi

as_user env STATE_DIR="$STATE_DIR" WORKSPACE="$WORKSPACE" \
  SESSION_USER="$USERNAME" BASE_PATH="$BASE_PATH" \
  PUBLIC_ORIGIN="$PUBLIC_ORIGIN" LITELLM_URL="$LITELLM_URL" \
  LITELLM_KEY="$LITELLM_KEY" MODELS_B64="$MODELS_B64" \
  PRIMARY_ALIAS="$PRIMARY_ALIAS" python3 "$LIB/configure.py"

# ------------------------------------------------------------------------------
# nginx
# ------------------------------------------------------------------------------
# OpenClaw refuses to be shown in a frame and has no setting for it, but
# ShinyProxy shows every app in one. nginx narrows that rule to "same site
# only" rather than removing it. It also puts back the path ShinyProxy strips.
#
# OpenClaw's page also opens its WebSocket at the session path without the
# final slash, an address ShinyProxy does not route. session.js, added to the
# page here, puts the slash back.
host="${PUBLIC_ORIGIN#*://}"
install -d -m 0755 /usr/share/session-web
cat > /usr/share/session-web/session.js <<EOF
(() => {
  const base = "$BASE_PATH";
  window.WebSocket = new Proxy(window.WebSocket, {
    construct(target, args, self) {
      const url = new URL(args[0], location.href);
      if (url.pathname === base) url.pathname = base + "/";
      return Reflect.construct(target, [url.href, ...args.slice(1)], self);
    },
  });
})();
EOF
cat > /etc/nginx/nginx.conf <<EOF
user www-data;
worker_processes 1;
pid /run/nginx.pid;
error_log /dev/stderr warn;
events { worker_connections 512; }
http {
  access_log off;
  # For session.js, the only file served from here. ShinyProxy forbids guessing,
  # so a browser won't run it without the right type.
  default_type application/javascript;
  map \$http_upgrade \$conn { default upgrade; '' ''; }
  map \$upstream_http_content_security_policy \$csp {
    default \$upstream_http_content_security_policy;
    "~^(?<a>.*)frame-ancestors 'none'(?<b>.*)\$" "\${a}frame-ancestors 'self'\${b}";
  }
  server {
    listen 8080;
    client_max_body_size 200m;
    proxy_http_version 1.1;
    proxy_buffering off;
    proxy_read_timeout 1h;
    proxy_send_timeout 1h;
    proxy_set_header Upgrade \$http_upgrade;
    proxy_set_header Connection \$conn;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Host $host;
    proxy_set_header X-Forwarded-Proto ${PUBLIC_ORIGIN%%:*};
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header Forwarded "";
    # Fixed, not passed on: this pod belongs to one user.
    proxy_set_header X-SP-UserId $USERNAME;
    proxy_hide_header X-Frame-Options;
    proxy_hide_header Content-Security-Policy;
    add_header Content-Security-Policy \$csp always;

    # Uncompressed, so the script tag can be added.
    proxy_set_header Accept-Encoding "";
    sub_filter '<head>' '<head><script src="$BASE_PATH/session.js"></script>';

    location = /session.js { root /usr/share/session-web; }
    location = $BASE_PATH/session.js {
      alias /usr/share/session-web/session.js;
    }
    location ^~ $BASE_PATH/ { proxy_pass http://127.0.0.1:18789; }
    location / { proxy_pass http://127.0.0.1:18789$BASE_PATH/; }
  }
}
EOF
nginx -t -q

# ------------------------------------------------------------------------------
# Start OpenClaw, then open the door
# ------------------------------------------------------------------------------
log "starting OpenClaw for $USERNAME at $BASE_PATH"
cd "$WORKSPACE"
# exec, so $! is OpenClaw itself and the stop signal reaches it.
exec_as_user openclaw gateway &
GATEWAY=$!

save_state() {
  as_user python3 "$LIB/session-state.py" save "$STATE_DIR" "$ARCHIVE" \
    || log "WARNING: could not save the session state"
}

# The gateway goes first so its databases are closed before the last copy.
stop() {
  trap - TERM INT
  log "stopping"
  kill -TERM "$GATEWAY" 2>/dev/null || true
  for _ in $(seq 40); do
    kill -0 "$GATEWAY" 2>/dev/null || break
    sleep 0.25
  done
  save_state
  log "state saved"
  exit 0
}
trap stop TERM INT

ready=""
for _ in $(seq 120); do
  kill -0 "$GATEWAY" 2>/dev/null || die "OpenClaw stopped during start-up"
  if curl -fsS -o /dev/null --max-time 2 -H "Host: $host" \
       -H "X-SP-UserId: $USERNAME" -H "X-Forwarded-For: 192.0.2.1" \
       -H "X-Forwarded-Proto: ${PUBLIC_ORIGIN%%:*}" \
       "http://127.0.0.1:18789$BASE_PATH/" 2>/dev/null; then
    ready=1
    break
  fi
  sleep 1
done
[ -n "$ready" ] || die "OpenClaw did not answer within two minutes"

nginx
log "ready"

# "wait" on the sleep, so a stop signal is handled at once.
while kill -0 "$GATEWAY" 2>/dev/null; do
  sleep "$SAVE_EVERY" &
  wait $! || true
  save_state
done
die "OpenClaw exited"
