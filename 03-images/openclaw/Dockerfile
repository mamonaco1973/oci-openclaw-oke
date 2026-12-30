# ==============================================================================
# Dockerfile - OpenClaw Session Image
# ------------------------------------------------------------------------------
# One container of this image is one user's OpenClaw. ShinyProxy launches it as
# a pod per signed-in user and proxies to :8080.
#
# Inside the pod:
#   nginx :8080       -> the only port other pods can reach (network policy)
#   openclaw :18789   -> loopback only
#
# The container starts as root only to look up the user in AD and start nginx.
# OpenClaw, and everything its agent runs, is that AD user.
# ==============================================================================

# Not the -browser variant: it keeps Chromium under /home, which the shared home
# folders are mounted over. Debian's own Chromium goes in /usr/bin instead.
FROM ghcr.io/openclaw/openclaw:2026.12.23

USER root

# ------------------------------------------------------------------------------
# Tools the agent can use
# ------------------------------------------------------------------------------
# Anything installed in a running session is lost with the pod, and there is no
# sudo, so tools belong here.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ldap-utils nginx-light python3 python3-pip python3-venv \
      jq less vim-tiny zip unzip ripgrep file poppler-utils pandoc \
      chromium fonts-dejavu-core \
 && rm -rf /var/lib/apt/lists/* /etc/nginx/sites-enabled/default

COPY openclaw/requirements.txt /tmp/requirements.txt
RUN pip3 install --no-cache-dir --break-system-packages \
      -r /tmp/requirements.txt \
 && rm /tmp/requirements.txt

# ------------------------------------------------------------------------------
# Remove the image's own user
# ------------------------------------------------------------------------------
# Every session runs as a real AD identity. The files stay owned by the old
# number, which no AD user can have (uidNumber starts at 10001).
RUN userdel node && ln -sf /app/openclaw.mjs /usr/local/bin/openclaw

# The runtime recreates a missing working directory at start, after the file
# share is mounted on /home, so it must not be under /home.
WORKDIR /

COPY openclaw/session-entrypoint.sh /usr/local/bin/session-entrypoint.sh
COPY openclaw/session-state.py openclaw/configure.py openclaw/AGENTS.md \
     common/session-identity.sh common/directory-sync.py \
     /usr/local/lib/session/
RUN chmod 0755 /usr/local/bin/session-entrypoint.sh \
 && chmod 0644 /usr/local/lib/session/* \
 && install -d -m 0711 /var/lib/openclaw

EXPOSE 8080

# tini stays PID 1 as root, so /proc/1/environ (which still holds the LDAP
# bind password) is unreadable by the session user.
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/session-entrypoint.sh"]
CMD []
