# ARG must be in global scope to be usable in FROM
ARG UV_VERSION=0.11.12

# uv — pinned multi-stage copy; ARG substitution only works in FROM, not COPY --from
FROM ghcr.io/astral-sh/uv:${UV_VERSION} AS uv-bin

FROM ubuntu:24.04

ARG VERSION=2026-05-11
ARG CLAUDE_CODE_VERSION=2.1.138
ARG CODEX_VERSION=0.130.0
ARG GEMINI_CLI_VERSION=0.41.2

LABEL org.opencontainers.image.version="${VERSION}"
LABEL org.opencontainers.image.title="ai-dev-container"
LABEL org.opencontainers.image.description="Project-agnostic AI-first dev container with Claude Code, Codex, and Gemini CLIs"

ENV DEBIAN_FRONTEND=noninteractive
# Shared Python install dir — all processes (including CLI wrappers) inherit this.
ENV UV_PYTHON_INSTALL_DIR=/opt/uv-python
# Default project venv location — deliberately OFF the bind-mounted /workspace,
# so `uv sync`/`uv run`/`mkvenv` never collide with a host venv at ./.venv (whose
# interpreter symlink would dangle in here). Overridable per-invocation.
ENV UV_PROJECT_ENVIRONMENT=/home/agent/.venv

COPY --from=uv-bin /uv /uvx /usr/local/bin/

# System packages
# hadolint ignore=DL3008
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl \
    git \
    iptables \
    libcap2-bin \
    ca-certificates \
    gnupg \
    procps \
    build-essential \
    jq \
    pkg-config \
    unzip \
    zip \
    file \
    less \
    ripgrep \
    libssl-dev \
    libffi-dev \
    && rm -rf /var/lib/apt/lists/*

# Node.js 22 LTS
# hadolint ignore=DL3008,DL4006
RUN curl -fsSL https://deb.nodesource.com/setup_22.x | bash - \
    && apt-get install -y --no-install-recommends nodejs \
    && rm -rf /var/lib/apt/lists/*

# AI CLIs — installed globally with pinned versions
RUN npm install -g \
    @anthropic-ai/claude-code@${CLAUDE_CODE_VERSION} \
    @openai/codex@${CODEX_VERSION} \
    @google/gemini-cli@${GEMINI_CLI_VERSION}

# Move CLI binaries aside so wrapper scripts can shadow them at /usr/local/bin/.
# npm's launchers in /usr/bin are *relative* symlinks (../lib/node_modules/...);
# moving them verbatim would dangle, so resolve to the real target and relink.
RUN mkdir -p /usr/local/lib/agent-cli-bin \
    && for cmd in claude codex gemini; do \
        target="$(readlink -f "$(command -v "$cmd")")"; \
        rm "$(command -v "$cmd")"; \
        ln -s "$target" "/usr/local/lib/agent-cli-bin/$cmd"; \
       done

# Non-root agent user (UID 1001)
RUN groupadd -g 1001 agent \
    && useradd -m -u 1001 -g agent -s /bin/bash agent

# Remove sudo entirely — no privilege escalation path
RUN apt-get purge -y --auto-remove sudo 2>/dev/null || true

# Agent state and cache roots — bind-mountable or named-volume targets
RUN mkdir -p \
        /agent-state/claude \
        /agent-state/codex \
        /agent-state/gemini \
        /agent-state/mcp \
        /agent-cache \
    && chown -R agent:agent /agent-state /agent-cache

# Shared Python install dir, writable by agent
RUN mkdir -p /opt/uv-python && chown agent:agent /opt/uv-python

# Pre-install Python 3.12 as agent user so runtime uv commands start fast
RUN su -s /bin/bash -c "uv python install 3.12" agent

# Workspace (project bind-mount target)
RUN mkdir -p /workspace && chown agent:agent /workspace

# Runtime scripts
COPY scripts/ /usr/local/share/ai-dev-container/
RUN chmod 755 /usr/local/share/ai-dev-container/*.sh /usr/local/share/ai-dev-container/mkvenv \
    && find /usr/local/share/ai-dev-container/init.d -name "*.sh" -exec chmod 755 {} \; \
    && find /usr/local/share/ai-dev-container/wrappers -type f -exec chmod 755 {} \; \
    # Shell hardening profile
    && ln -s /usr/local/share/ai-dev-container/harden-shell.sh /etc/profile.d/99-harden.sh \
    # Auto-activate the project venv ($UV_PROJECT_ENVIRONMENT) for login shells
    && ln -s /usr/local/share/ai-dev-container/venv-activate.sh /etc/profile.d/zz-venv.sh \
    # `mkvenv` helper on PATH
    && ln -s /usr/local/share/ai-dev-container/mkvenv /usr/local/bin/mkvenv \
    # CLI wrapper symlinks shadow the moved npm binaries
    && ln -s /usr/local/share/ai-dev-container/wrappers/claude  /usr/local/bin/claude \
    && ln -s /usr/local/share/ai-dev-container/wrappers/codex   /usr/local/bin/codex \
    && ln -s /usr/local/share/ai-dev-container/wrappers/gemini  /usr/local/bin/gemini

ENTRYPOINT ["/usr/local/share/ai-dev-container/entrypoint.sh"]
