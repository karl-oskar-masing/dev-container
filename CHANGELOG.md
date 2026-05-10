# CHANGELOG

All changes to the `kom/ai-dev-container` Docker image are documented here.  
Versioning is date-based (`YYYY-MM-DD`). Docker Hub: `karloskarmasing/ai-dev-container`.

---

## [2026-05-10]

### Changed
- **Access model: `docker exec`, not SSH.** Removed the in-container OpenSSH server entirely. Reach the container with `docker compose exec -u agent ai-dev bash -l` (or `docker exec -u 1001 -it <name> bash -l`). For remote access, SSH to the host (e.g. via Tailscale) and `docker exec` there.
- Entrypoint now runs the egress firewall and the `/tmp` socket-purge loop, drops `NET_ADMIN`/`NET_RAW` from the bounding capability set, then `exec`s `sleep infinity` (was `exec sshd -D`).
- `docker-compose.yml` now sets `init: true`; removed the `2222:22` port mapping and the `authorized_keys` bind mount.

### Removed
- `openssh-server` package, `sshd_config` hardening, `/var/run/sshd`, `/home/agent/.ssh`, and `init.d/05-ssh-keygen.sh` (runtime host-key generation).
- Inbound TCP 22 rule from the egress firewall.

### Security
- Because there is no sshd, the runtime no longer needs `SYS_CHROOT` / `SETUID` / `SETGID` / `CHOWN` / `AUDIT_WRITE` or `seccomp:unconfined` on hardened hosts. The default posture is back to `cap_drop: ALL` + `NET_ADMIN`/`NET_RAW` (firewall only), `no-new-privileges: true`, and the stock seccomp profile.
- After the egress firewall is configured, `NET_ADMIN` and `NET_RAW` are dropped from the container bounding set via `capsh`. No subsequent process — including `docker exec` sessions running as root — can raise those capabilities. `docker compose exec -u agent` sessions have an empty effective capability set, verified by a structure test.

---

## [2026-05-09]

### Updated
- **AI CLI versions**: Claude Code 2.1.119 → 2.1.138, Codex 0.125.0 → 0.130.0, Gemini CLI 0.39.1 → 0.41.2
- **uv 0.11.7 → 0.11.12**: fixes GHSA-82j2-j2ch-gfr8 (rustls-webpki DoS via malformed CRL BIT STRING, HIGH)

### Security
- **CVE-2026-31431** (`linux-libc-dev`): no fix available upstream; added to `.trivyignore`. Package provides kernel headers only — the host kernel runs in the container, not this package's code.

### AI CLI versions
| CLI | npm package | version |
|-----|-------------|---------|
| Claude Code | `@anthropic-ai/claude-code` | 2.1.138 |
| Codex | `@openai/codex` | 0.130.0 |
| Gemini CLI | `@google/gemini-cli` | 0.41.2 |

---

## [2026-04-26]

### Added
- **Polyglot tooling**: `build-essential`, `jq`, `pkg-config`, `ripgrep`, `unzip`, `zip`, `file`, `less`, `libssl-dev`, `libffi-dev` added to base apt install
- **uv 0.11.7** system-wide via pinned multi-stage copy (`ghcr.io/astral-sh/uv:0.11.7`); no installer script
- **Python 3.12** pre-installed at build time by agent user into `/opt/uv-python` (`UV_PYTHON_INSTALL_DIR`)
- **Isolated agent state directories**: `/agent-state/{claude,codex,gemini,mcp}` and `/agent-cache`, owned by `agent:agent`
- **CLI wrapper scripts** (`scripts/wrappers/claude|codex|gemini`): each wrapper sets a distinct `HOME`, `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, and `XDG_CACHE_HOME` so CLI auth/config never lands under `/workspace`
- **`init.d/` hook directory** (`scripts/init.d/`): entrypoint now sources scripts in sorted order, enabling derived images to extend startup without forking `entrypoint.sh`
- **`EXTRA_ALLOWED_HOSTS`** environment variable support in `firewall.sh`: comma-separated hostnames added to the egress allowlist at container startup (validated; port 80/443 only)
- **Python/uv egress hosts** added to default firewall allowlist: `pypi.org`, `files.pythonhosted.org`, `astral.sh`
- **npm global prefix** redirect to `$HOME/.npm-global` for the agent user (via `harden-shell.sh`), so MCP servers and tools can be installed without hitting root-owned paths
- **Named volumes** for `/agent-state` and `/agent-cache` in `docker-compose.yml`; Docker socket mount documented as commented opt-in
- **Pinned test tool versions** in `test.sh`: `trivy:0.62.1`, `container-structure-test:v1.19.3`

### Fixed
- **SSH inbound blocked**: `firewall.sh` now adds an explicit `INPUT -p tcp --dport 22 -j ACCEPT` rule; previously all inbound was dropped, making SSH unreachable after firewall apply
- **Unpinned AI CLI versions**: `@anthropic-ai/claude-code`, `@openai/codex`, `@google/gemini-cli` are now installed with explicit version ARGs

### AI CLI versions
| CLI | npm package | version |
|-----|-------------|---------|
| Claude Code | `@anthropic-ai/claude-code` | 2.1.119 |
| Codex | `@openai/codex` | 0.125.0 |
| Gemini CLI | `@google/gemini-cli` | 0.39.1 |

---

## [2026-04-22] — Initial release

### Added
- **Base image**: Ubuntu 24.04 LTS
- **SSH server**: key-based auth only; root login, password auth, and PAM disabled
- **AI CLIs** (system-wide via Node 22 LTS):
  - Claude Code (`@anthropic-ai/claude-code`)
  - Codex (`@openai/codex`)
  - Gemini CLI (`@google/gemini-cli`)
- **Non-root `agent` user** (UID/GID 1001) as the sole runtime user; `sudo` removed entirely
- **Egress firewall** (`scripts/firewall.sh`): iptables default-deny with domain allowlist resolved at startup; IPv6 blocked via `ip6tables`
- **VS Code IPC hardening** (`scripts/harden-shell.sh`): dangerous environment variables unset in every login shell via `/etc/profile.d/99-harden.sh`
- **Socket cleanup loop** in entrypoint: background process continuously removes VS Code IPC and Git sockets from `/tmp`
- **`docker-compose.yml`**: reference runtime config with `cap_drop: ALL`, `NET_ADMIN`/`NET_RAW` re-add, `no-new-privileges`, and read-only SSH key mount
