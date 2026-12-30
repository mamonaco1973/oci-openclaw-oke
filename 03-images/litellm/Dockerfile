# ==============================================================================
# Dockerfile - LiteLLM Proxy
# ------------------------------------------------------------------------------
# The one place in the cluster with OCI Generative AI access. OpenClaw sessions
# call it like an OpenAI server, so they never hold Oracle credentials. The model
# list is mounted from a ConfigMap (05-shinyproxy/litellm.tf).
# ==============================================================================

FROM python:3.13-slim

# oci is Oracle's SDK. It signs the calls (05-shinyproxy/litellm/oci_signin.py).
RUN pip install --no-cache-dir 'litellm[proxy]==1.112.1' oci==2.195.1 \
 && useradd --system --uid 10001 --create-home litellm

USER 10001
EXPOSE 4000
ENTRYPOINT ["litellm", "--config", "/etc/litellm/config.yaml", "--port", "4000"]
