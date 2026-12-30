#!/bin/bash
# ==============================================================================
# check_env.sh - confirm the tools, the Oracle Cloud login and the models
# ------------------------------------------------------------------------------
# Oracle Cloud: ~/.oci/config, which the OCI CLI and Terraform both read. The
# user needs to be an administrator: the lab gives permissions to its own pods
# and servers.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

echo "NOTE: Checking for the required commands."
for cmd in oci terraform jq docker kubectl python3 curl; do
  if ! command -v "${cmd}" > /dev/null 2>&1; then
    echo "ERROR: Required command not found: ${cmd}" >&2
    exit 1
  fi
done

docker info > /dev/null 2>&1 || {
  echo "ERROR: Can't reach Docker. Start it, or add this user to the docker" \
       "group." >&2
  exit 1
}
echo "NOTE: All required commands are available, and Docker is running."

regions=$(oci iam region-subscription list --query 'data[]."region-name"' \
  --output json 2> /dev/null) || {
  echo "ERROR: Oracle Cloud login failed. Check ~/.oci/config." >&2
  exit 1
}
echo "NOTE: Signed in to Oracle Cloud."

# ==============================================================================
# MODELS
# A model in Oracle's list can still refuse every call. Better to find out now
# than after the build.
# ==============================================================================

source ./genai-config.sh

if ! genai_model_aliases | grep -qxF "${GENAI_PRIMARY}"; then
  echo "ERROR: GENAI_PRIMARY is '${GENAI_PRIMARY}', which is not in" \
       "GENAI_MODELS." >&2
  exit 1
fi

if ! jq -e --arg r "${GENAI_REGION}" 'index($r)' <<< "${regions}" > /dev/null
then
  echo "ERROR: This tenancy is not subscribed to ${GENAI_REGION}, where the" \
       "models are. Subscribe in the console, under Region Management." >&2
  exit 1
fi

echo "NOTE: Calling each model once, in ${GENAI_REGION}."
failed=0
for model in $(genai_model_ids); do
  if result=$(python3 ./probe_genai.py --check "${model}" \
      --region "${GENAI_REGION}" 2>&1); then
    echo "NOTE: ${result}"
  else
    echo "ERROR: ${result}" >&2
    failed=1
  fi
done

if [[ "${failed}" -ne 0 ]]; then
  echo "ERROR: Run ./probe_genai.py to see what this tenancy can use, then" \
       "update genai-config.sh." >&2
  exit 1
fi
echo "NOTE: Every model in genai-config.sh answers."
