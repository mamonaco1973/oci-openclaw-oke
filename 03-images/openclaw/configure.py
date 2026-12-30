#!/usr/bin/env python3
"""Write this session's OpenClaw settings.

Runs as the user, before the gateway starts. The user's own settings, restored
from their last session, are kept. Only the keys this lab depends on are set
here, because most of them change with every session.

Environment:
  STATE_DIR, WORKSPACE   where OpenClaw keeps its state and the user's files
  SESSION_USER           the signed-in user, the only one allowed in
  BASE_PATH              ShinyProxy's path for this session, no trailing slash
  PUBLIC_ORIGIN          https://<load balancer name>
  LITELLM_URL, LITELLM_KEY
  MODELS_B64             base64 JSON list of {alias, display, max_tokens, ...}
  PRIMARY_ALIAS          model used until the user picks another
"""

import base64
import json
import os
import pathlib

env = os.environ


def merge(base, extra):
    """Return base with extra laid over it, nested dicts included."""
    out = dict(base)
    for key, value in extra.items():
        if isinstance(value, dict) and isinstance(out.get(key), dict):
            out[key] = merge(out[key], value)
        else:
            out[key] = value
    return out


def main():
    path = pathlib.Path(env["STATE_DIR"]) / "openclaw.json"
    try:
        config = json.loads(path.read_text())
    except (FileNotFoundError, ValueError):
        config = {}

    models = json.loads(base64.b64decode(env["MODELS_B64"]))
    managed = {
        "gateway": {
            "mode": "local",
            # nginx, in this container, is the only client.
            "bind": "loopback",
            "port": 18789,
            "trustedProxies": ["127.0.0.1"],
            "publicOrigin": env["PUBLIC_ORIGIN"],
            "auth": {
                # ShinyProxy has already signed the user in, and nginx states
                # who the pod belongs to. No second login, no pairing code.
                "mode": "trusted-proxy",
                "trustedProxy": {
                    "userHeader": "x-sp-userid",
                    "allowUsers": [env["SESSION_USER"]],
                    "allowLoopback": True,
                    "deviceAutoApprove": {
                        "enabled": True,
                        "scopes": [
                            "operator.admin", "operator.read",
                            "operator.write", "operator.approvals",
                            "operator.pairing", "operator.questions",
                        ],
                    },
                },
            },
            "controlUi": {
                "basePath": env["BASE_PATH"],
                "communityInvite": False,
            },
        },
        "models": {
            "providers": {
                "litellm": {
                    "baseUrl": env["LITELLM_URL"],
                    "apiKey": env["LITELLM_KEY"],
                    "api": "openai-completions",
                    "models": [
                        {"id": m["alias"], "name": m["display"],
                         # Oracle refuses a request over the model's limit, and
                         # OpenClaw would otherwise assume a larger window than
                         # GPT-OSS has.
                         "maxTokens": m["max_tokens"],
                         "contextWindow": 128000}
                        for m in models
                    ],
                },
            },
        },
        "agents": {
            "defaults": {
                "workspace": env["WORKSPACE"],
                # AGENTS.md is supplied; skip the "who am I?" first chat.
                "skipBootstrap": True,
            },
        },
        # The container is the boundary, so commands run without asking.
        "tools": {"exec": {"mode": "full"}},
        # Chromium's own sandbox needs privileges the pod doesn't have.
        "browser": {
            "enabled": True,
            "headless": True,
            "noSandbox": True,
            "executablePath": "/usr/bin/chromium",
        },
        # The image is pinned; an in-place update would vanish with the pod.
        "update": {"checkOnStart": False},
    }
    config = merge(config, managed)

    # Keep the user's model choice, unless that model is no longer offered. A
    # saved model that is only the default they were given last time is not a
    # choice, so a new default replaces it.
    offered = {f"litellm/{m['alias']}" for m in models}
    default = f"litellm/{env['PRIMARY_ALIAS']}"
    given = path.with_name("default-model.txt")
    last_given = given.read_text().strip() if given.exists() else None
    model = config["agents"]["defaults"].get("model")
    current = model.get("primary") if isinstance(model, dict) else model
    if current not in offered or current == last_given:
        config["agents"]["defaults"]["model"] = {"primary": default}
    given.write_text(default + "\n")

    path.write_text(json.dumps(config, indent=2))
    path.chmod(0o600)


if __name__ == "__main__":
    main()
