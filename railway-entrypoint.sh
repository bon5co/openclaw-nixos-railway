#!/usr/bin/env bash
set -euo pipefail

# Railway injects PORT and its healthcheck dials THAT port, not the app's own default. A template
# that listens on its upstream default passes locally and then fails every deploy with
# "service unavailable" — an earlier template in this workspace lost about 30 turns to exactly this.
export OPENCLAW_GATEWAY_PORT="${PORT:-18789}"

# Bind off-loopback so Railway can route to it. Upstream refuses to serve an unauthenticated
# non-loopback gateway, which is the behaviour this template depends on.
export OPENCLAW_GATEWAY_BIND="${OPENCLAW_GATEWAY_BIND:-lan}"

# Auth defaults ON. If the deployer supplied no token we mint one rather than starting open; it is
# printed once here so it can be copied out of the deploy log, and it persists on the volume.
TOKEN_FILE="${OPENCLAW_HOME}/.gateway-token"
if [ -z "${OPENCLAW_GATEWAY_TOKEN:-}" ]; then
  if [ -s "$TOKEN_FILE" ]; then
    OPENCLAW_GATEWAY_TOKEN="$(cat "$TOKEN_FILE")"
  else
    OPENCLAW_GATEWAY_TOKEN="$(openssl rand -hex 24)"
    mkdir -p "$OPENCLAW_HOME"
    printf '%s' "$OPENCLAW_GATEWAY_TOKEN" > "$TOKEN_FILE"
    chmod 600 "$TOKEN_FILE"
    echo "[entrypoint] generated a gateway token and stored it at $TOKEN_FILE"
    echo "[entrypoint] OPENCLAW_GATEWAY_TOKEN=$OPENCLAW_GATEWAY_TOKEN"
    echo "[entrypoint] set that as a service variable to keep it across volume resets"
  fi
fi
export OPENCLAW_GATEWAY_TOKEN

# First boot needs a config; --baseline is the non-interactive path that creates config, workspace
# and session folders without running the guided onboarding.
if [ ! -f "${OPENCLAW_HOME}/openclaw.json" ] && [ ! -f "${OPENCLAW_HOME}/config.json" ]; then
  echo "[entrypoint] no config found — creating baseline"
  openclaw setup --baseline || true
fi

# OpenClaw 2026.12 rejects every gateway-authenticated route (POST /tools/invoke, the Control UI
# socket) that arrives with proxy-shaped headers unless the proxy's source address is listed in
# gateway.trustedProxies: "403 proxy_attribution_required". Railway's edge reaches the container
# from the 100.64.0.0/10 range and rewrites X-Forwarded-For, so that range is the narrow allowlist.
# Written on every boot so it also lands on volumes created before the setting existed; set
# OPENCLAW_TRUSTED_PROXIES (comma-separated CIDRs or addresses) to use a different list.
TRUSTED_PROXIES="${OPENCLAW_TRUSTED_PROXIES:-100.64.0.0/10}"
TRUSTED_JSON="[\"$(printf '%s' "$TRUSTED_PROXIES" | sed 's/[[:space:]]//g; s/,/","/g')\"]"
openclaw config set gateway.trustedProxies "$TRUSTED_JSON" --strict-json \
  && echo "[entrypoint] gateway.trustedProxies = $TRUSTED_JSON" \
  || echo "[entrypoint] WARNING: could not set gateway.trustedProxies; routes behind the Railway edge answer 403"

echo "[entrypoint] starting gateway on 0.0.0.0:${OPENCLAW_GATEWAY_PORT}"
exec openclaw gateway run --force
