#!/usr/bin/env bash
# ==============================================================================
# genai-config.sh - which OCI Generative AI models OpenClaw is offered
# ------------------------------------------------------------------------------
# The one place to edit that list. apply.sh and check_env.sh source this file
# and hand it to Terraform, so LiteLLM, the OpenClaw model picker and the
# pre-flight check all describe the same models.
#
# A model Oracle lists can still refuse every call, so check_env.sh calls each
# entry once before anything is built. To see what this tenancy can use, run
# ./probe_genai.py --region us-chicago-1.
#
# These are the models oci-openclaw serves.
#
# Format:
#   "<alias>|<model>|<display name>|<max tokens>|<nostream>"
#
#   alias       what OpenClaw stores. Keep it stable when the model changes.
#   display     what people see in the model picker
#   max tokens  longest reply. Oracle refuses a request that asks for more than
#               the model allows, and both Llama models stop at 4096.
#   nostream    for a model whose streamed replies break. LiteLLM then waits for
#               the whole reply before passing it on.
# ==============================================================================

GENAI_MODELS=(
  "gpt-oss-120b|openai.gpt-oss-120b|GPT-OSS 120B|8192|"
  "gpt-oss-20b|openai.gpt-oss-20b|GPT-OSS 20B|8192|"
  "llama-maverick|meta.llama-4-maverick-17b-128e-instruct-fp8|Llama 4 Maverick|4096|nostream"
  "llama-scout|meta.llama-4-scout-17b-16e-instruct|Llama 4 Scout|4096|"
)

# The model agents start with. Must be one of the aliases above.
GENAI_PRIMARY="gpt-oss-120b"

# Where the models are called. Not the lab's region: Ashburn has none of these.
export GENAI_REGION="${GENAI_REGION:-us-chicago-1}"

# ==============================================================================
# MODEL HELPERS
# ==============================================================================

# JSON array of model objects, for TF_VAR_models.
genai_models_json() {
  local entry alias model display max stream
  for entry in "${GENAI_MODELS[@]}"; do
    IFS='|' read -r alias model display max stream <<< "${entry}"
    jq -n --arg alias "${alias}" --arg model "${model}" \
      --arg display "${display}" --argjson max "${max}" \
      --arg stream "${stream}" \
      '{alias: $alias, model: $model, display: $display, max_tokens: $max,
        native_streaming: ($stream != "nostream")}'
  done | jq -s '.'
}

genai_model_ids() {
  printf '%s\n' "${GENAI_MODELS[@]}" | cut -d'|' -f2
}

genai_model_aliases() {
  printf '%s\n' "${GENAI_MODELS[@]}" | cut -d'|' -f1
}

# ==============================================================================
# TENANCY
# The lab runs in the home region, the only one where Oracle accepts changes to
# policies and dynamic groups. It goes in the root compartment unless
# OCI_COMPARTMENT_ID names another.
# ==============================================================================
lab_export_env() {
  TENANCY_OCID=$(awk -F= '/^tenancy[[:space:]]*=/ {
    gsub(/[[:space:]]/, "", $2); print $2; exit }' ~/.oci/config)
  OCI_COMPARTMENT_ID="${OCI_COMPARTMENT_ID:-${TENANCY_OCID}}"
  LAB_REGION=$(oci iam region-subscription list --raw-output \
    --query 'data[?"is-home-region"]."region-name" | [0]')
  # The mini-AD module calls the OCI CLI itself; this points it here too.
  OCI_CLI_REGION="${LAB_REGION}"
  export TENANCY_OCID OCI_COMPARTMENT_ID LAB_REGION OCI_CLI_REGION

  TF_VAR_tenancy_ocid="${TENANCY_OCID}"
  TF_VAR_compartment_ocid="${OCI_COMPARTMENT_ID}"
  TF_VAR_region="${LAB_REGION}"
  TF_VAR_models="$(genai_models_json)"
  TF_VAR_primary_alias="${GENAI_PRIMARY}"
  TF_VAR_genai_region="${GENAI_REGION}"
  export TF_VAR_tenancy_ocid TF_VAR_compartment_ocid TF_VAR_region \
    TF_VAR_models TF_VAR_primary_alias TF_VAR_genai_region
}

# lab_kubeconfig FILE CLUSTER_ID: point kubectl at the cluster. Oracle's file is
# right apart from how it signs in (see cluster_token.sh).
lab_kubeconfig() {
  local user
  oci ce cluster create-kubeconfig --file "$1" --cluster-id "$2" \
    --region "${LAB_REGION}" --token-version 2.0.0 \
    --kube-endpoint PUBLIC_ENDPOINT > /dev/null
  user=$(kubectl --kubeconfig "$1" config view --minify \
    -o jsonpath='{.contexts[0].context.user}')
  kubectl --kubeconfig "$1" config unset "users.${user}" > /dev/null
  kubectl --kubeconfig "$1" config set-credentials "${user}" \
    --exec-api-version client.authentication.k8s.io/v1beta1 \
    --exec-interactive-mode Never \
    --exec-command "${PWD}/cluster_token.sh" \
    --exec-arg "$2" --exec-arg "${LAB_REGION}" > /dev/null
}
