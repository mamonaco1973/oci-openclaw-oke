# ==============================================================================
# Dockerfile - Web Pages Session Image
# ------------------------------------------------------------------------------
# One container of this image is Apache showing one user their own home folder,
# so they can open the pages and games their agent made. ShinyProxy launches it
# as a pod per signed-in user and proxies to :8080.
#
# The container starts as root only to look up the user in AD. Apache itself
# runs as that user, so it can read what they can and nothing else.
# ==============================================================================

FROM debian:trixie-slim

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      apache2 ldap-utils python3 tini \
 && rm -rf /var/lib/apt/lists/*

# Must not be under /home, which the file share is mounted over.
WORKDIR /

COPY web/httpd.conf /etc/session-web/httpd.conf
COPY web/listing.css web/listing.js /usr/share/session-web/
COPY web/session-entrypoint.sh /usr/local/bin/session-entrypoint.sh
COPY common/session-identity.sh common/directory-sync.py \
     /usr/local/lib/session/
RUN chmod 0755 /usr/local/bin/session-entrypoint.sh \
 && chmod 0644 /usr/local/lib/session/* /etc/session-web/* \
      /usr/share/session-web/*

EXPOSE 8080

# tini stays PID 1 as root, so /proc/1/environ (which still holds the LDAP
# bind password) is unreadable by the session user.
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/session-entrypoint.sh"]
