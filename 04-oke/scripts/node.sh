#!/bin/bash
# ==============================================================================
# node.sh - first boot of a cluster server
# ------------------------------------------------------------------------------
# Oracle's own setup script joins the server to the cluster. This adds two
# things around it: the whole disk, and a helper that lets the server pull
# images with its own identity.
#
# Terraform fills in the taint for session servers.
# ==============================================================================

set -euo pipefail

# The image uses 47 GB, whatever size the disk is.
/usr/libexec/oci-growfs -y || true

# Oracle's credential helper for its image registry, pinned and checked.
helper=/usr/local/bin/credential-provider-oke
release=https://github.com/oracle-devrel/oke-credential-provider-for-ocir
release+=/releases/download/v0.1.1
curl -fsSL --retry 10 --retry-delay 5 --retry-connrefused -o "$helper" \
  "$release/oke-credential-provider-for-ocir-linux-amd64"
echo "7e49eaa1195254f82147ef44cbb3dc3e0a9b04ac9807e04f144492ddfe870a55  $helper" \
  | sha256sum -c -
chmod 755 "$helper"

config=/etc/kubernetes/credential-provider-config.yaml
mkdir -p /etc/kubernetes
cat > "$config" <<'YAML'
apiVersion: kubelet.config.k8s.io/v1
kind: CredentialProviderConfig
providers:
  - name: credential-provider-oke
    apiVersion: credentialprovider.kubelet.k8s.io/v1
    matchImages: ["*.ocir.io"]
    defaultCacheDuration: 55m
    env:
      - {name: REGISTRY_TOKEN_PATH, value: /20180419/docker/token}
      - {name: DEFAULT_USER, value: BEARER_TOKEN}
      - {name: REGISTRY_PROTOCOL, value: https}
      - {name: OCIR_AUTH_METHOD, value: INSTANCE_PRINCIPAL}
      - {name: TOKEN_VALIDATION, value: enabled}
YAML

curl -fsS --retry 10 -H "Authorization: Bearer Oracle" \
  http://169.254.169.254/opc/v2/instance/metadata/oke_init_script \
  | base64 --decode > /var/run/oke-init.sh
bash /var/run/oke-init.sh --kubelet-extra-args "${kubelet_args} \
--image-credential-provider-bin-dir=/usr/local/bin \
--image-credential-provider-config=$config"
