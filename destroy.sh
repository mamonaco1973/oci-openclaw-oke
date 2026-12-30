#!/bin/bash
# ==============================================================================
# destroy.sh - tear the lab down, then check nothing is left
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"
./check_env.sh > /dev/null

CLUSTER="openclaw-oke"
NS="openclaw"

source ./genai-config.sh
lab_export_env

# Cut a silent request short and ask again, rather than wait on it.
oci_retry() {
  local try
  for try in 1 2 3 4 5; do
    timeout 60 oci "$@" && return 0
    echo "NOTE: Oracle Cloud did not answer (try ${try} of 5)." >&2
    sleep 5
  done
  return 1
}

# ==============================================================================
# SESSIONS AND APPS
# While a pod mounts the file share, Kubernetes won't delete the claim and
# Terraform waits on it forever. So ShinyProxy goes first, then its sessions.
# ==============================================================================
# A list, not a lookup: a failed lookup would pass for "no cluster".
found=$(oci_retry ce cluster list --compartment-id "${OCI_COMPARTMENT_ID}" \
  --name "${CLUSTER}" --all --output json)
cluster_id=$(jq -r '.data[]? | select(."lifecycle-state" == "ACTIVE") | .id' \
  <<< "${found}")
if [[ -n "${cluster_id}" ]]; then
  echo "NOTE: Stopping ShinyProxy and removing session pods..."
  kube_dir=$(mktemp -d)
  trap 'rm -rf "${kube_dir}"' EXIT
  export KUBECONFIG="${kube_dir}/config"
  lab_kubeconfig "${KUBECONFIG}" "${cluster_id}"
  kubectl -n "${NS}" delete deployment shinyproxy \
    --ignore-not-found --wait=true --timeout=180s
  kubectl -n "${NS}" delete pod -l openanalytics.eu/sp-proxied-app=true \
    --ignore-not-found --wait=true --timeout=300s

  echo "NOTE: Destroying 05-shinyproxy..."
  terraform -chdir=05-shinyproxy init
  terraform -chdir=05-shinyproxy destroy -auto-approve
else
  echo "NOTE: Cluster ${CLUSTER} not found; skipping 05-shinyproxy."
fi

# ==============================================================================
# EVERYTHING ELSE
# ==============================================================================
for phase in 04-oke 03-images 02-storage 01-directory; do
  echo "NOTE: Destroying ${phase}..."
  terraform -chdir="${phase}" init
  terraform -chdir="${phase}" destroy -auto-approve
done

# ==============================================================================
# LEFTOVERS
# Asks Oracle Cloud, not Terraform. Fails if it can't be asked: no answer must
# not look like "nothing left".
#
# Everything carries the lab's tag, session servers included. The mini-AD
# module's parts don't, so they are found by name. Oracle's search runs a minute
# or two behind, hence the wait.
# ==============================================================================
QUERY="query all resources where
  (freeformTags.key = 'lab' && freeformTags.value = 'oci-openclaw-oke')
  || displayName =~ 'openclaw-oke' || displayName =~ 'mini-ad-dc-openclaw'
  || displayName =~ 'mini-ad-dc-sentinel-openclaw'"

leftovers() {
  oci_retry search resource structured-search --query-text "${QUERY}" \
    --limit 200 --output json | jq -r '.data.items[]
    | select((."lifecycle-state" // "" | ascii_downcase)
        | IN("terminated", "deleted", "terminating", "deleting") | not)
    | "\(."resource-type"):\(."display-name")"' | sort -u
}

echo "NOTE: Checking for anything the lab left behind."
left=""
for _ in $(seq 1 12); do
  left=$(leftovers) || left="could not ask Oracle Cloud"
  [[ -z "${left}" ]] && break
  sleep 15
done

if [[ -n "${left}" ]]; then
  echo "ERROR: Still present: ${left}" >&2
  exit 1
fi
echo "NOTE: Nothing left in Oracle Cloud. Teardown complete."
