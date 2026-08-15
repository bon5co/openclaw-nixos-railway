# OpenClaw on nix — a headless agent sandbox where the agent can install anything at runtime.
#
# Base is the nix package manager on a minimal userland (154 MB), not a full NixOS with systemd:
# systemd in an unprivileged container buys nothing here, and the value is `nix run` / `nix profile
# add` being available to the agent at runtime.
#
# Digest-pinned deliberately. `latest` moves, and a published template is read at deploy time by
# strangers who did not choose the version.
FROM nixos/nix@sha256:7a007c766426c1877758ddc5cb87a965ac131fc78c582ce0083d922d51ae945c

ENV NIX_CONFIG="experimental-features = nix-command flakes"

# `nixpkgs#nodejs` copies from the binary cache; `nixpkgs#nodejs_22` builds from source and would
# turn this layer into a compile. Measured 2026-08-15 — do not "upgrade" that attribute casually.
#
# Only what the base actually lacks. Verified 2026-08-15 against nixos/nix: it already provides
# coreutils, grep, curl and git, and adding those again fails the build with "An existing package
# already provides the following file". Genuinely missing: sed, openssl, node.
RUN nix profile add \
      nixpkgs#nodejs \
      nixpkgs#gnused \
      nixpkgs#openssl \
      nixpkgs#ripgrep \
 && nix store gc

ENV PATH=/root/.nix-profile/bin:/opt/npm/bin:$PATH \
    NPM_CONFIG_PREFIX=/opt/npm

ARG OPENCLAW_VERSION=2026.7.1-2
RUN mkdir -p /opt/npm && npm install -g --no-fund --no-audit "openclaw@${OPENCLAW_VERSION}"

# Everything stateful lives under /home/node so ONE volume covers it. Upstream splits state across
# two trees — ~/.openclaw for config and workspace, and ~/.config/openclaw for the OAuth-token
# encryption key — and a volume mounted only at ~/.openclaw silently loses the key material on
# redeploy. Mounting the whole home directory is what makes that correct.
ENV HOME=/home/node \
    XDG_CONFIG_HOME=/home/node/.config \
    OPENCLAW_HOME=/home/node/.openclaw \
    OPENCLAW_STATE_DIR=/home/node/.openclaw \
    OPENCLAW_WORKSPACE_DIR=/home/node/.openclaw/workspace \
    OPENCLAW_AUTH_PROFILE_SECRET_DIR=/home/node/.config/openclaw

RUN mkdir -p /home/node/.openclaw /home/node/.config/openclaw

COPY railway-entrypoint.sh /usr/local/bin/railway-entrypoint.sh
RUN chmod +x /usr/local/bin/railway-entrypoint.sh

EXPOSE 18789
ENTRYPOINT ["/usr/local/bin/railway-entrypoint.sh"]
