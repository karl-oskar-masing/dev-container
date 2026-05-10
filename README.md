# ai-dev-container

[![test](https://github.com/masing-ai/dev-container/actions/workflows/test.yml/badge.svg)](https://github.com/masing-ai/dev-container/actions/workflows/test.yml)

A hardened, project-agnostic base image for AI-driven development. Published to Docker Hub as [`karloskarmasing/ai-dev-container:<YYYY-MM-DD>`](https://hub.docker.com/r/karloskarmasing/ai-dev-container).

Projects `docker exec` into a running container and work inside `/workspace`. The image is intentionally lean — projects extend it by layering their own dependencies on top.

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
- **No remote listener** — the container runs no daemon. You reach it with `docker exec`. For remote access, SSH to the *host* (e.g. via Tailscale) and `docker exec` there.
- **Egress firewall** — iptables default-deny with an explicit domain allowlist (AI APIs, GitHub, npm, PyPI) resolved at startup; IPv6 fully blocked. Add project-specific hosts via `EXTRA_ALLOWED_HOSTS`
- **VS Code IPC hardening** — dangerous env vars unset on every login so agents can't escape via a forwarded VS Code socket
- **Runtime caps** — `cap_drop: ALL` with only `NET_ADMIN`/`NET_RAW` re-added (needed by iptables); dropped from the bounding set after firewall setup so no `docker exec` session can raise them; `no-new-privileges: true`

## Quick start

```bash
# 1. Point /workspace at your project (edit docker-compose.yml)
#    volumes:
#      - /path/to/your/project:/workspace:z

# 2. Start the container
docker compose up -d

# 3. Get a shell and authenticate each CLI once — tokens persist in the agent-state volume
docker compose exec -u agent ai-dev bash -l
claude auth login   # Claude Code (subscription)
codex login         # Codex (subscription)
gemini auth login   # Gemini CLI (subscription)
```

Authentication tokens are saved to `/agent-state/<cli>` via the wrapper scripts and survive `docker compose down/up`. You only need to log in once per named volume.

Your project is available at `/workspace` inside the container.

*Need to reach this from another machine? SSH to the host (Tailscale works well) and run the `docker exec` there — the container has no SSH server of its own.*

## CLI wrappers

Each AI CLI (`claude`, `codex`, `gemini`) is wrapped by a script that redirects `HOME`, `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, and `XDG_CACHE_HOME` to `/agent-state/<cli>`. This means:

- Subscription auth tokens are stored in the named volume, not in `/workspace`
- Each CLI's config is fully isolated from the others
- Tokens survive container restarts as long as the volume exists (`docker volume rm <project>_agent-state` to reset)

If you prefer API key auth, set `ANTHROPIC_API_KEY` / `OPENAI_API_KEY` / `GEMINI_API_KEY` in the environment (see `docker-compose.yml`).

## Python projects

Don't put the project venv at `<repo>/.venv` — that path is inside the bind-mounted `/workspace`, so a venv created on the host shows up in here with an interpreter symlink pointing at a host path that doesn't exist (and the Python version usually differs). The image steers you away from that:

- `UV_PROJECT_ENVIRONMENT=/home/agent/.venv` is set image-wide, so `uv sync` / `uv run` / `uv add` put the venv there automatically.
- `mkvenv` (on `PATH`) creates that venv for the plain-`venv` workflow; run it from your project dir and it also does `uv pip install -e .` if a `pyproject.toml`/`setup.py` is present. `mkvenv --bare` skips the install.
- Login shells (`bash -l`) auto-activate the venv once it exists, so `python`/`pip` resolve to it.

```bash
cd /workspace
mkvenv                       # create venv at /home/agent/.venv (+ editable install)
python -m yourpackage ...    # auto-activated in new login shells
```

The venv lives outside the named volumes, so it's recreated after `docker compose down` — `mkvenv` again; it's fast because the uv package cache is on the `agent-cache` volume.

## Extending the image

The `init.d/` hook directory lets derived images extend startup without forking `entrypoint.sh`:

```dockerfile
FROM karloskarmasing/ai-dev-container:2026-05-11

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
