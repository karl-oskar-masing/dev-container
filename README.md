# ai-dev-container

[![test](https://github.com/masing-ai/dev-container/actions/workflows/test.yml/badge.svg)](https://github.com/masing-ai/dev-container/actions/workflows/test.yml)

A hardened, project-agnostic base image for AI-driven development. Published to Docker Hub as [`karloskarmasing/ai-dev-container:<YYYY-MM-DD>`](https://hub.docker.com/r/karloskarmasing/ai-dev-container).

Projects SSH into a running container and work inside `/workspace`. The image is intentionally lean — projects extend it by layering their own dependencies on top.

## What's inside

| Component | Version |
|-----------|---------|
| Base OS | Ubuntu 24.04 LTS |
| Node.js | 22 LTS |
| Claude Code | 2.1.138 |
| Codex | 0.130.0 |
| Gemini CLI | 0.41.2 |
| uv | 0.11.12 |
| Python | 3.12 (pre-installed via uv) |

**Polyglot base packages**: `build-essential`, `git`, `curl`, `jq`, `ripgrep`, `unzip`, `zip`, `file`, `less`, `libssl-dev`, `libffi-dev`, `pkg-config`

## Security model

- **Non-root agent user** (UID/GID 1001) — `sudo` removed entirely from the image
- **SSH only** — key-based auth; password auth, root login, and PAM all disabled
- **Egress firewall** — iptables default-deny with an explicit domain allowlist (AI APIs, GitHub, npm, PyPI) resolved at startup; IPv6 fully blocked. Add project-specific hosts via `EXTRA_ALLOWED_HOSTS`
- **VS Code IPC hardening** — dangerous env vars unset on every login so agents can't escape via a forwarded VS Code socket
- **Runtime caps** — `cap_drop: ALL` with only `NET_ADMIN`/`NET_RAW` re-added (needed by iptables); `no-new-privileges: true`
- **SSH host keys** — generated fresh at container startup, never baked into image layers

## Quick start

```bash
# 1. Copy your SSH public key
cp ~/.ssh/id_ed25519.pub ./authorized_keys
chmod 600 ./authorized_keys

# 2. Point /workspace at your project (edit docker-compose.yml)
#    volumes:
#      - /path/to/your/project:/workspace:z

# 3. Start the container
docker compose up -d

# 4. SSH in and authenticate each CLI once — tokens persist in the agent-state volume
ssh -p 2222 agent@localhost
claude auth login   # Claude Code (subscription)
codex login         # Codex (subscription)
gemini auth login   # Gemini CLI (subscription)
```

Authentication tokens are saved to `/agent-state/<cli>` via the wrapper scripts and survive `docker compose down/up`. You only need to log in once per named volume.

Your project is available at `/workspace` inside the container.

## CLI wrappers

Each AI CLI (`claude`, `codex`, `gemini`) is wrapped by a script that redirects `HOME`, `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, and `XDG_CACHE_HOME` to `/agent-state/<cli>`. This means:

- Subscription auth tokens are stored in the named volume, not in `/workspace`
- Each CLI's config is fully isolated from the others
- Tokens survive container restarts as long as the volume exists (`docker volume rm <project>_agent-state` to reset)

If you prefer API key auth, set `ANTHROPIC_API_KEY` / `OPENAI_API_KEY` / `GEMINI_API_KEY` in the environment (see `docker-compose.yml`).

## Extending the image

The `init.d/` hook directory lets derived images extend startup without forking `entrypoint.sh`:

```dockerfile
FROM karloskarmasing/ai-dev-container:2026-05-09

COPY scripts/init.d/20-my-setup.sh /usr/local/share/ai-dev-container/init.d/
RUN chmod 755 /usr/local/share/ai-dev-container/init.d/20-my-setup.sh
```

Scripts in `init.d/` are sourced in lexicographic order at container startup.

## Development

```bash
./test.sh        # lint → misconfig scan → build → CVE scan → structure tests
./build-push.sh  # build + push :VERSION and :latest to Docker Hub
```

All test tooling (hadolint, trivy, container-structure-test) runs via Docker — no local installs needed beyond Docker itself.

## Versioning

Releases are date-tagged (`YYYY-MM-DD`). See [CHANGELOG.md](CHANGELOG.md) for the full history.
