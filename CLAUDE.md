# oci-openclaw-oke

OpenClaw as a ShinyProxy app on OKE, a port of gcp-openclaw-gke. One private
agent pod per AD user, in the browser. Default model GPT-OSS 120B. Two more
tiles share the home folder: Web Pages (Apache, directory listing first) and VS
Code.

## Layout

- `genai-config.sh`: the model list, the default, and which region is used
- `apply.sh`, `validate.sh`, `destroy.sh`, `check_env.sh`
- `get_password.sh`: the application URL and every login
- `cluster_token.sh`: signs kubectl and Terraform in to the cluster
- `01-directory`, `02-storage`, `03-images`, `04-oke`, `05-shinyproxy`
- `04-oke/calico/`: applied by `apply.sh` with kubectl, not by Terraform
- `03-images/openclaw/`: the session image; `common/` is shared with VS Code

## Things to know

- The session image must not keep anything needed under `/home`: the file share
  is mounted over it.
- Chats are SQLite in WAL mode and can't live on the file share.
  `session-state.py` copies them to `~/.local/share/openclaw/state.tar.gz` and
  restores them.
- OpenClaw refuses to start if restored folders are open to group or others.
- OpenClaw opens its WebSocket without the final slash; `session.js`, added by
  nginx, puts it back.
- `MODELS_B64` is base64 because it passes through YAML and pod settings intact.
- The lab runs in the home region: policies and dynamic groups can only be
  changed there, and the mini-AD module has no second provider. The models are
  called in Chicago; Ashburn has none of them.
- LiteLLM's proxy has no setting for workload identity.
  `05-shinyproxy/litellm/oci_signin.py` passes it a signer before each call, and
  renews the token, which the signer does not do by itself.
- That permission is tied to `openclaw/litellm` (namespace and service account)
  and the cluster's OCID, in `04-oke/iam.tf`. It needs an enhanced cluster.
- Llama 4 replies stop at 4096 tokens, and Oracle refuses requests for more. The
  limit has to be set in OpenClaw's settings (`configure.py`), not LiteLLM's.
- Calico matches an `ip_block` against pods, servers and services alike, so the
  whole VCN is excluded and what a session may reach is named.
- A pod can start on a new server before Calico enforces its policy.
  `session-identity.sh` waits until the metadata address stops answering.
- `oci ce cluster generate-token` signed with the API key got a 401 from the
  cluster, for an administrator, on Kubernetes 1.35 and 1.36. The same command
  with a session token works. `cluster_token.sh` makes one from the API key.
- kubectl asks for a password when its token is empty, and hangs a script.
- The servers run Oracle Linux 8. Its curl has no `--retry-all-errors`.
- A server that fails to join holds its node pool for 20 minutes, and Terraform
  with it. Its console history shows the setup script's output.
- The Calico version goes with the Kubernetes version. Oracle publishes the pairs.
- Servers pull images with their own identity through a kubelet helper
  (`04-oke/scripts/node.sh`). They learn their dynamic groups at boot, so the
  policy has to exist first.
- No OCI Vault: a deleted one lingers and blocks the next build. Passwords are in
  phase 01's Terraform state.
- The load balancer is Terraform's and points at the permanent server's address.
  If that server is replaced, run `apply.sh` again.
- `destroy.sh` must remove ShinyProxy and the sessions before Terraform, or the
  file share claim never deletes.

## House rules

- Comments are at most 80 characters wide and explain why, not what.
- Every script uses `set -euo pipefail` and is safe to rerun.
- Names carry an `openclaw` marker; the leftover check depends on it.
- No sudo and no Oracle credentials in sessions. No personal email addresses.
