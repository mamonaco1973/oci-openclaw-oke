#!/bin/bash
# ==============================================================================
# validate.sh - prove the lab works, the way a user would see it
# ------------------------------------------------------------------------------
# Signs in as jsmith and rpatel, starts a real OpenClaw session for each, tests
# them, and stops them again. The demo users, edavis and akumar, are left
# alone. If jsmith or rpatel already has a session open, it is restarted.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

source ./genai-config.sh
lab_export_env

NS="openclaw"
USERS=(jsmith rpatel)
TMP=$(mktemp -d)
CHECKS=0
FAILED=0

pass() { CHECKS=$((CHECKS + 1)); echo "PASS ${CHECKS}: $1"; }
fail() {
  CHECKS=$((CHECKS + 1))
  FAILED=$((FAILED + 1))
  echo "FAIL ${CHECKS}: $1"
}

# check DESCRIPTION COMMAND... : passes if the command succeeds
check() {
  local what="$1"
  shift
  if "$@" > "${TMP}/out" 2>&1; then
    pass "${what}"
  else
    fail "${what}"
    tail -n 3 "${TMP}/out" | sed 's/^/        /'
  fi
}

# refused DESCRIPTION COMMAND... : passes if the command fails, as long as a
# harmless one still works the same way. A broken login must not look like a
# locked door.
refused() {
  local what="$1" control=(k get pods)
  shift
  [[ "$1" == "in_session" ]] && control=(in_session "$2" true)
  if "$@" > "${TMP}/out" 2>&1; then
    fail "${what}"
  elif "${control[@]}" > "${TMP}/out" 2>&1; then
    pass "${what}"
  else
    fail "${what} (could not be tested)"
  fi
}

# The OCI CLI takes seconds to issue a login and each lasts four minutes, so one
# is shared by every kubectl call for two.
kube_token() {
  local fresh
  if [[ -z "$(find "${TMP}/token" -mmin -2 2> /dev/null)" ]]; then
    fresh=$(mktemp "${TMP}/token.XXXXXX")
    ./cluster_token.sh "${CLUSTER_ID}" "${LAB_REGION}" \
      | jq -er .status.token > "${fresh}" || return 1
    mv "${fresh}" "${TMP}/token"
  fi
  cat "${TMP}/token"
}

# Without a token kubectl stops and asks for a password, so don't start it.
k() {
  local token
  token=$(kube_token) && [[ -n "${token}" ]] || return 1
  kubectl --kubeconfig /dev/null --server "${CLUSTER_URL}" \
    --certificate-authority "${TMP}/ca.pem" --token "${token}" \
    -n "${NS}" "$@"
}

# ==============================================================================
# WEB HELPERS
# ==============================================================================
# -k because the load balancer's certificate is self-signed.
web() {
  local user="$1"
  shift
  curl -sk --max-time 90 -b "${TMP}/${user}.jar" -c "${TMP}/${user}.jar" "$@"
}

password() { jq -r --arg u "$1" '.[$u]' "${TMP}/passwords"; }

sign_in() {
  local user="$1" token
  token=$(web "${user}" "${URL}/login" \
    | grep -oP 'name="_csrf"[^>]*value="\K[^"]+' | head -1 || true)
  web "${user}" -o /dev/null "${URL}/login" \
    --data-urlencode "username=${user}" \
    --data-urlencode "password=$(password "${user}")" \
    ${token:+--data-urlencode "_csrf=${token}"}
  web "${user}" "${URL}/api/proxy" | jq -e '.status == "success"' > /dev/null
}

# Stops every session the user has, and waits for the pods to finish saving.
stop_sessions() {
  local user="$1" id
  for id in $(web "${user}" "${URL}/api/proxy" | jq -r '.data[]?.id'); do
    web "${user}" -o /dev/null -X PUT -H 'Content-Type: application/json' \
      -d '{"status":"Stopping"}' "${URL}/api/proxy/${id}/status"
    k wait --for=delete pod "sp-pod-${id}-0" --timeout=90s \
      > /dev/null 2>&1 || true
  done
  # ShinyProxy forgets the session a moment after the pod goes, and refuses a
  # new one until then.
  for _ in $(seq 20); do
    web "${user}" "${URL}/api/proxy" | jq -e '.data == []' > /dev/null && break
    sleep 1
  done
}

# start_app USER APP: leaves the session's id in $TMP/<user>.id once it is up.
start_app() {
  local user="$1" app="$2" id state
  id=$(web "${user}" -X POST -H 'Content-Type: application/json' -d '{}' \
    "${URL}/app_i/${app}/_" | jq -r '.data.id')
  [[ -n "${id}" && "${id}" != "null" ]] || return 1
  for _ in $(seq 10); do
    state=$(web "${user}" \
      "${URL}/api/proxy/${id}/status?watch=true&timeout=45" \
      | jq -r '.data.status')
    [[ "${state}" == "Up" ]] && break
    [[ "${state}" == "New" ]] || return 1
  done
  [[ "${state}" == "Up" ]] || return 1
  echo "${id}" > "${TMP}/${user}.id"
}

# ShinyProxy names a session's pod after its id.
pod_of() { echo "sp-pod-$(cat "${TMP}/$1.id")-0"; }

# Runs a command in the user's session as that user, the way the agent does.
in_session() {
  local user="$1"
  shift
  # -i, so a program can be passed in on standard input.
  k exec -i "$(pod_of "${user}")" -- setpriv --reuid="${user}" \
    --regid="$(k exec "$(pod_of "${user}")" -- id -g "${user}")" \
    --init-groups env "HOME=/home/${user}" "$@"
}

cleanup() {
  for user in "${USERS[@]}"; do
    [[ -s "${TMP}/${user}.id" ]] && stop_sessions "${user}" &
  done
  wait
  rm -rf "${TMP}"
}
trap cleanup EXIT

# ==============================================================================
# CHECKS
# ==============================================================================
echo "========================================"
echo "OpenClaw on OKE"
echo "========================================"

terraform -chdir=01-directory output -json passwords > "${TMP}/passwords"
CLUSTER_ID=$(terraform -chdir=04-oke output -raw cluster_id)
CLUSTER_URL=$(terraform -chdir=04-oke output -raw cluster_url)
terraform -chdir=04-oke output -raw cluster_ca | base64 -d > "${TMP}/ca.pem"
URL="https://$(terraform -chdir=04-oke output -raw public_host)"

# The load balancer needs a few health checks to pass before it sends anything
# on. One good answer can be followed by an error, so wait for ten in a row.
steady=0
for _ in $(seq 100); do
  if [[ "$(curl -sk -o /dev/null -w '%{http_code}' --max-time 5 \
      "${URL}/login" || true)" == "200" ]]; then
    steady=$((steady + 1))
  else
    steady=0
  fi
  [[ "${steady}" -ge 10 ]] && break
  sleep 3
done
check "the sign-in page answers over HTTPS" \
  curl -fsk -o /dev/null --max-time 10 "${URL}/login"

for user in "${USERS[@]}"; do
  check "${user} signs in with an AD password" sign_in "${user}"
done

for user in "${USERS[@]}"; do stop_sessions "${user}"; done

echo "NOTE: Starting two sessions. A new server takes a few minutes."
for user in "${USERS[@]}"; do
  start_app "${user}" openclaw 2> /dev/null &
done
wait
for user in "${USERS[@]}"; do
  check "${user}'s OpenClaw is up" test -s "${TMP}/${user}.id"
done
if [[ "${FAILED}" -gt 0 ]]; then
  echo "ERROR: Can't test sessions that did not start." >&2
  exit 1
fi

both_running() {
  k wait --for=condition=Ready --timeout=10s \
    pod "$(pod_of jsmith)" "$(pod_of rpatel)"
}
check "each user has their own pod" both_running

runs_as_user() {
  k exec "$(pod_of jsmith)" -- ps -eo user:20,args \
    | grep -E '^jsmith .*openclaw gateway'
}
check "OpenClaw runs as jsmith, not root" runs_as_user

target() {
  web jsmith "${URL}/api/proxy/$(cat "${TMP}/jsmith.id")" \
    | jq -r '.data.runtimeValues.SHINYPROXY_PUBLIC_PATH'
}
framed() {
  web jsmith -D - -o /dev/null "${URL}$(target)" \
    | grep -i "content-security-policy.*frame-ancestors 'self'"
}
check "the page can be shown inside ShinyProxy" framed

# Without it the page loads but never connects. The browser refuses to run it
# if the type is wrong.
page_script() {
  web jsmith -D - -o /dev/null "${URL}$(target)session.js" \
    | grep -i '^content-type: application/javascript'
}
check "the browser can run the connection fix" page_script

# 101 means the live chat connection made it through every proxy. curl then
# waits for more and times out, so its own exit code says nothing.
websocket() {
  local headers
  headers=$(web jsmith --http1.1 --max-time 5 -D - -o /dev/null \
    -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
    -H 'Sec-WebSocket-Version: 13' \
    -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' \
    -H "Origin: ${URL}" "${URL}$(target)" || true)
  grep ' 101' <<< "${headers}"
}
check "the live chat connection opens" websocket

default_model() {
  k exec "$(pod_of jsmith)" -- jq -e --arg m "litellm/${GENAI_PRIMARY}" \
    '.agents.defaults.model.primary == $m' \
    /var/lib/openclaw/jsmith/openclaw.json
}
check "the default model is ${GENAI_PRIMARY}" default_model

# Three tool calls in a row, each after the last one's result. An agent is no
# use without them, and a model that chats can still get them wrong.
model_answers() {
  in_session jsmith timeout 80 python3 - <<'PY'
import json, urllib.request
cfg = json.load(open("/var/lib/openclaw/jsmith/openclaw.json"))
llm = cfg["models"]["providers"]["litellm"]
model = cfg["agents"]["defaults"]["model"]["primary"].split("/", 1)[1]
tool = {"type": "function", "function": {
    "name": "open_box", "description": "Open a box and read what is inside",
    "parameters": {"type": "object", "required": ["box"], "properties": {
        "box": {"type": "string"}}}}}
messages = [{"role": "user", "content":
    "Open box A. Each box names the next one to open. Keep going until a box "
    "holds a colour, then reply with that colour."}]
boxes = {"A": "Now open box B", "B": "Now open box C", "C": "The colour teal"}
opened = []
for _ in range(6):
    req = urllib.request.Request(
        llm["baseUrl"] + "/chat/completions",
        json.dumps({"model": model, "max_tokens": 2000, "tools": [tool],
                    "messages": messages}).encode(),
        {"Content-Type": "application/json",
         "Authorization": "Bearer " + llm["apiKey"]})
    reply = json.load(urllib.request.urlopen(req, timeout=40))
    msg = reply["choices"][0]["message"]
    messages.append(msg)
    if not msg.get("tool_calls"):
        break
    for call in msg["tool_calls"]:
        box = json.loads(call["function"]["arguments"])["box"][-1].upper()
        opened.append(box)
        messages.append({"role": "tool", "tool_call_id": call["id"],
                         "content": boxes[box]})
assert opened == ["A", "B", "C"], opened
assert "teal" in msg["content"].lower(), msg
PY
}
check "the model answers, and uses a tool three times in a row" model_answers

check "jsmith can read the shared sales data" \
  in_session jsmith head -1 /nfs/data/sales.csv
in_session jsmith touch /home/jsmith/openclaw/.private-test
# Without this, the two refusals below could pass because nothing works.
check "rpatel can list their own files" in_session rpatel ls /home/rpatel
refused "rpatel cannot list jsmith's files" \
  in_session rpatel ls /home/jsmith
refused "rpatel cannot reach them through /nfs either" \
  in_session rpatel cat /nfs/home/jsmith/openclaw/.private-test
in_session jsmith rm -f /home/jsmith/openclaw/.private-test

refused "a session has no sudo" in_session jsmith sudo -n true
refused "a session cannot get an Oracle login from its server" \
  in_session jsmith curl -s --max-time 4 -H 'Authorization: Bearer Oracle' \
  'http://169.254.169.254/opc/v2/identity/cert.pem'
refused "a session cannot reach the Kubernetes API" \
  in_session jsmith curl -sk --max-time 4 \
  'https://kubernetes.default.svc/version'
node_ip=$(k get pod "$(pod_of jsmith)" -o jsonpath='{.status.hostIP}')
refused "a session cannot reach its server's own services" \
  in_session jsmith curl -sk --max-time 4 "https://${node_ip}:10250/healthz"
nfs_ip=$(terraform -chdir=02-storage output -raw nfs_ip)
refused "a session cannot talk to the file server directly" \
  in_session jsmith timeout 4 bash -c "echo > /dev/tcp/${nfs_ip}/2049"
shinyproxy_ip=$(k get pod -l app.kubernetes.io/name=shinyproxy \
  -o jsonpath='{.items[0].status.podIP}')
refused "a session cannot reach ShinyProxy's status port" \
  in_session jsmith curl -s --max-time 4 \
  "http://${shinyproxy_ip}:9090/actuator/health"
rpatel_ip=$(k get pod "$(pod_of rpatel)" -o jsonpath='{.status.podIP}')
refused "one session cannot connect to another" \
  in_session jsmith curl -s --max-time 4 "http://${rpatel_ip}:8080/"

# ==============================================================================
# STOP AND COME BACK
# ==============================================================================
# The marker sits with the chats, on the pod's own disk, so only the saved copy
# can bring it back.
marker="validate-$(date +%s)"
in_session jsmith sh -c \
  "echo ${marker} > /var/lib/openclaw/jsmith/validate.txt"
old_pod=$(pod_of jsmith)
echo "NOTE: Stopping jsmith's session and starting a new one."
stop_sessions jsmith
refused "stopping the session removes its pod" k get pod "${old_pod}"
rm -f "${TMP}/jsmith.id"
start_app jsmith openclaw || true
restored() {
  in_session jsmith grep -q "${marker}" /var/lib/openclaw/jsmith/validate.txt
}
check "chats and settings return in the new session" restored

# ==============================================================================
# WEB PAGES
# ==============================================================================
# A page written in the OpenClaw session, opened through the Web Pages app.
page="validate-page"
in_session jsmith sh -c "mkdir -p ~/openclaw/${page} &&
  echo '<h1>${marker}</h1>' > ~/openclaw/${page}/index.html"
openclaw_id=$(cat "${TMP}/jsmith.id")
start_app jsmith web || true
page_has() { web jsmith -L "${URL}$(target)$1" | grep "$2"; }
check "Web Pages opens on a list of the home folder" \
  page_has "" 'href="openclaw/"'
check "a page made in OpenClaw opens there" \
  page_has "openclaw/${page}" "${marker}"
hidden() {
  [[ "$(web jsmith -o /dev/null -w '%{http_code}' \
    "${URL}$(target).local/share/openclaw/state.tar.gz")" == "403" ]]
}
check "it does not serve hidden files" hidden
echo "${openclaw_id}" > "${TMP}/jsmith.id"
in_session jsmith sh -c "rm -r ~/openclaw/${page}" || true

echo ""
if [[ "${FAILED}" -gt 0 ]]; then
  echo "ERROR: ${FAILED} of ${CHECKS} checks failed." >&2
  exit 1
fi
echo "All ${CHECKS} checks passed"
echo ""
echo "NOTE: Open       ${URL}"
echo "NOTE: Sign in as edavis or akumar. Passwords: ./get_password.sh"
echo "NOTE: The certificate is self-signed, so the browser warns once."
