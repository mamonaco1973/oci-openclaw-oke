#!/bin/bash
# ==============================================================================
# apply.sh - build the OpenClaw on OKE lab
# ------------------------------------------------------------------------------
#   1. 01-directory   network, passwords and the mini-AD domain controller
#   2. 02-storage     File Storage share, for home folders and shared data
#   3. 03-images      image repositories, then build and push the five images
#   4. 04-oke         OKE cluster, permission to call the models, load balancer
#   5. 05-shinyproxy  LiteLLM, ShinyProxy, network policies and the rest
#
# Safe to rerun. The models come from genai-config.sh.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

./check_env.sh

source ./genai-config.sh
lab_export_env

# ==============================================================================
# 1 TO 3: DIRECTORY, STORAGE AND REGISTRY
# ==============================================================================
for phase in 01-directory 02-storage 03-images; do
  echo "NOTE: Building ${phase}..."
  terraform -chdir="${phase}" init
  terraform -chdir="${phase}" apply -auto-approve
done

# ==============================================================================
# IMAGES
# One tag for all five: a hash of everything that goes into them. Unchanged
# files give the same tag, and a rerun leaves the cluster alone.
# ==============================================================================
cd 03-images

registry=$(terraform output -raw registry)
image_tag=$(find common openclaw vscode web shinyproxy litellm -type f -print0 \
  | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-12)
echo "NOTE: Image tag: ${image_tag}"

# A login that lasts an hour, from the OCI CLI's own. No auth token is created.
registry_host=$(terraform output -raw registry_host)
oci raw-request --http-method GET \
  --target-uri "https://${registry_host}/20180419/docker/token" \
  | jq -r .data.token \
  | docker login -u BEARER_TOKEN --password-stdin "${registry_host}"

# build NAME DOCKERFILE CONTEXT
build() {
  echo "NOTE: Building the ${1} image..."
  docker build --platform linux/amd64 -f "$2" \
    -t "${registry}/openclaw-${1}:${image_tag}" "$3"
  docker push "${registry}/openclaw-${1}:${image_tag}"
}

build session    openclaw/Dockerfile   .
build vscode     vscode/Dockerfile     .
build web        web/Dockerfile        .
build shinyproxy shinyproxy/Dockerfile shinyproxy
build litellm    litellm/Dockerfile    litellm

cd ..

# ==============================================================================
# 4 AND 5: CLUSTER AND APPS
# ==============================================================================
echo "NOTE: Building 04-oke..."
terraform -chdir=04-oke init
terraform -chdir=04-oke apply -auto-approve

mkdir -p "${HOME}/.kube"
lab_kubeconfig "${HOME}/.kube/config" \
  "$(terraform -chdir=04-oke output -raw cluster_id)"
echo "NOTE: kubectl now points at the openclaw-oke cluster."

# In place before any session can start.
echo "NOTE: Installing Calico, which enforces the network policies..."
kubectl apply --server-side --force-conflicts -k 04-oke/calico > /dev/null
kubectl -n kube-system rollout status daemonset/calico-node --timeout=300s

echo "NOTE: Building 05-shinyproxy..."
terraform -chdir=05-shinyproxy init
terraform -chdir=05-shinyproxy apply -auto-approve \
  -var "image_tag=${image_tag}"

echo ""
./validate.sh
