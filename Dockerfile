FROM node:22-slim

# Base tools useful to the agent
RUN apt-get update && apt-get install -y --no-install-recommends \
    git \
    curl \
    ca-certificates \
    ripgrep \
    jq \
    less \
    procps \
    openssh-client \
    python3 \
    python3-pip \
    && rm -rf /var/lib/apt/lists/*

# Playwright OS libraries (the only part that needs root). Browser *binaries* are
# version-specific per project and installed by the agent at runtime into a
# persisted volume (no root needed) — see run.sh / PLAYWRIGHT_BROWSERS_PATH below.
# Installed before the CACHEBUST layer so `--update` (claude bump) keeps this cached.
RUN npx --yes playwright@latest install-deps chromium \
    && rm -rf /var/lib/apt/lists/*

# Claude Code CLI — CACHEBUST invalidates this layer to force an update (see run.sh --update)
ARG CACHEBUST=1
RUN npm install -g @anthropic-ai/claude-code

# Non-root user: --dangerously-skip-permissions refuses to run as root
RUN useradd -m -s /bin/bash agent
USER agent
WORKDIR /workspace

# Pre-create dirs owned by agent: Docker copies this ownership into the named
# volumes on first creation (otherwise they would be initialized as root and the
# agent could not write to them — login creds / browser downloads would fail)
RUN mkdir -p /home/agent/.claude /home/agent/.cache/ms-playwright

# Claude config/auth persisted via volume (see run.sh)
ENV CLAUDE_CONFIG_DIR=/home/agent/.claude

# Playwright browser cache — persisted via volume so each project installs its
# matching browser version once (npx playwright install) and reuses it after.
ENV PLAYWRIGHT_BROWSERS_PATH=/home/agent/.cache/ms-playwright

ENTRYPOINT ["claude", "--dangerously-skip-permissions"]
