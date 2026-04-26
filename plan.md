# Plan: Expand dev-container for isolated agentic development

## Context

The current image ships Ubuntu 24.04, Node 22, SSH, and the Claude Code, Codex, and Gemini CLIs. That is enough for simple repositories, but it is not yet enough for the intended operating model:

- Claude Code may run with `--dangerously-skip-permissions` inside the container.
- Claude may call Codex and Gemini as helper CLIs.
- Agents need enough common build tooling to work on arbitrary projects.
- Some MCP servers authenticate globally and write tokens/config into process-level home or XDG locations.
- Those global auth stores must be isolated from each other and from the mounted project workspace.

This plan should therefore cover two related tracks:

1. Add practical polyglot development tooling: uv-managed Python, compilers, and common shell utilities.
2. Add an isolation model for agent CLI state and MCP auth state, so "global" auth is global only inside a scoped container profile.

## Design Principles

- Keep the project workspace mounted at `/workspace`; do not store CLI auth or MCP state there.
- Keep the runtime user non-root. `sudo` should remain absent.
- Treat Docker socket access as an explicit, documented opt-in because it effectively grants host-level control.
- Prefer per-tool `HOME`/`XDG_*` isolation over multiple Linux users for the first pass. It is easier to compose with SSH login, npm-installed CLIs, and Claude spawning helper commands.
- Make auth/state directories bind-mountable so users can choose ephemeral state, per-project state, or a persistent named profile.
- Do not rely on `latest` tags for important build inputs if reproducibility matters.
- **Autonomy inside the container is the goal.** Security controls are at the boundary (egress firewall, capability drops, non-root user). Inside the container, agents must be able to install packages, bind to localhost ports, write to `/tmp`, spawn subprocesses, and run test suites without hitting permission walls. Any restriction that fires during normal agentic coding work is a design flaw, not a safety feature.
- **The base image is a floor, not a ceiling.** Projects build `FROM` this image and layer their own runtimes, registries, and MCP server dependencies on top. The security scaffolding (firewall script, entrypoint, agent state directories) must be designed so derived images can extend it without forking it.

## Files to modify

- `Dockerfile`
- `scripts/firewall.sh`
- `scripts/entrypoint.sh`
- `docker-compose.yml`
- `tests/structure-test.yml`
- `CHANGELOG.md`
- `CLAUDE.md`
- Add `scripts/wrappers/` for CLI isolation wrappers.
- Add `scripts/init.d/` hook directory for derived-image entrypoint extensions (see Section 7).
- Add `docs/extending.md` — the "build on top" guide for downstream projects.

---

## Review Findings Against Current Setup

These findings come from the current `Dockerfile`, `docker-compose.yml`, and runtime scripts.

### High priority

- `scripts/firewall.sh` sets `INPUT DROP` but does not allow new inbound SSH on TCP 22. With the current `ports: "2222:22"` mapping, SSH access will be blocked after the firewall is applied. Add an explicit `INPUT -p tcp --dport 22 -j ACCEPT` rule before starting `sshd`, or replace SSH with a different access model and remove the exposed port.
- The current image installs the three agent CLIs globally with unpinned `npm install -g` package specs. That means a rebuild can silently change Claude Code, Codex, or Gemini behavior, which is especially risky when they are run with permission bypass flags. Pin CLI package versions for each date-tagged release, record the resolved versions in `CHANGELOG.md`, and update intentionally.
- The current `docker-compose.yml` injects all provider API keys into the whole container environment. That is convenient, but any agent, subprocess, test, MCP server, or compromised dependency can read every provider key. For the intended "Claude may call Codex/Gemini" workflow this may be acceptable, but the plan should document it as a trust decision and prefer wrapper-scoped env files or per-tool auth state where practical.
- DNS egress is currently allowed to any UDP/TCP port 53 destination. This is useful for dynamic allowlist resolution, but with agents running in dangerous permission modes it remains a meaningful exfiltration channel. Decide whether to keep this as a usability tradeoff or restrict DNS to Docker's embedded resolver / known resolvers.
- The firewall only supports HTTPS/HTTP to a hardcoded domain list. That is too tight for agentic development across real projects unless there is a documented, runtime-configurable extension path. `EXTRA_ALLOWED_HOSTS` should support project-specific package registries, private git hosts, model/MCP endpoints, and optionally port/protocol overrides.
- The container keeps `NET_ADMIN` and `NET_RAW` in order for the root entrypoint to apply iptables. Confirm that the interactive `agent` SSH sessions do not receive effective network-admin capabilities. If they do, move firewall setup outside the long-lived container process path or drop capabilities before starting sshd.

### Medium priority

- The current image has no isolated `/agent-state` or `/agent-cache` roots, so global CLI and MCP auth will default to the runtime home unless wrappers are implemented.
- The base toolchain is still narrow for "develop and test" work: no compiler toolchain, Python/uv, `jq`, `ripgrep`, `pkg-config`, archive tools, or native-extension headers.
- `docker-compose.yml` does not yet persist agent state/cache volumes, so even after wrappers are added the default compose profile would lose auth/config state unless the user customizes it.
- The test suite checks command presence and SSH config, but does not test firewall reachability, agent state directories, wrapper behavior, uv/Python availability, or named volume expectations.
- `Dockerfile` currently uses the NodeSource `curl | bash` installer and the test harness uses `trivy:latest` / `container-structure-test:latest`. These are acceptable for a first cut, but they weaken reproducibility. Pin external build/test inputs where practical, especially around release validation.
- `authorized_keys` is mounted from `./authorized_keys`, while `/path/to/project:/workspace:z` is a placeholder. Document a first-run workflow that creates the key file with correct permissions and replaces the workspace path, otherwise users will hit compose startup or SSH auth failures before reaching the isolation model.
- `scripts/harden-shell.sh` unsets `GIT_ASKPASS` and VS Code bridge variables for login shells only. That helps with Remote SSH, but agent commands launched without a login shell may not see the profile script. Keep the `/tmp` socket cleanup loop, and consider moving critical environment scrubbing into wrapper scripts as well.

### Intentional tradeoffs to keep

- Keep the project workspace writable. A read-only root filesystem would improve isolation, but it is likely to break package managers, language servers, browser automation, and test runners unless paired with a careful set of writable tmpfs/cache mounts.
- Keep Docker socket access opt-in only. It gives agents practical build/test room, but it is equivalent to broad host control.
- Keep the runtime user non-root and `sudo` absent. This is one of the main boundaries that makes dangerous agent modes acceptable inside the container.
- Keep the "all agents can operate inside `/workspace`" model. This is not a sandbox between Claude, Codex, Gemini, and project code; it is a boundary between the agentic workspace and the host.

---

## 1. `Dockerfile`: Polyglot Tooling

### a) Expand apt install block

Add the minimum practical toolset for agentic development:

- `build-essential`: gcc/g++/make/libc headers for native extensions.
- `jq`: common JSON tooling used by agents and scripts.
- `pkg-config`: needed by many native package builds.
- `unzip`, `zip`, `file`, `less`, `ripgrep`: low-risk tools frequently assumed by coding agents.

Optional, but useful for Python/native extension coverage:

- `libssl-dev`
- `libffi-dev`

The optional libraries increase image size and CVE surface. Decide based on whether this image should be a broad "works on most repos" base or a tighter base that projects extend.

### b) Install uv system-wide

Install uv via a multi-stage copy rather than running an installer script.

Important nuance: avoid `ghcr.io/astral-sh/uv:latest`. Use a pinned version tag, and ideally a digest, so image builds are reproducible and hadolint/trivy results are stable.

Example shape:

```dockerfile
ARG UV_VERSION=0.6.x
COPY --from=ghcr.io/astral-sh/uv:${UV_VERSION} /uv /uvx /usr/local/bin/
```

### c) Pre-install Python as the `agent` user

Pre-install Python 3.12 after the `agent` user exists. Run uv as `agent` so uv's Python cache is owned by the runtime user.

Prefer pinning an exact patch version if deterministic rebuilds matter:

```dockerfile
RUN su -s /bin/bash -c "uv python install 3.12" agent
```

or:

```dockerfile
RUN su -s /bin/bash -c "uv python install 3.12.x" agent
```

Tradeoff:

- `3.12` tracks newer patch releases.
- `3.12.x` gives more reproducibility, but requires intentional updates for Python patch releases.

### d) Version bump

If this becomes the next release, update the image version consistently in:

- `Dockerfile` `ARG VERSION`
- `docker-compose.yml` image tag and build arg
- `test.sh`
- `build-push.sh`
- `CHANGELOG.md`

The current plan previously missed `test.sh` and `build-push.sh`.

### e) Pin agent CLI package versions

Replace unversioned global installs with release-pinned package specs:

```dockerfile
ARG CLAUDE_CODE_VERSION=x.y.z
ARG CODEX_VERSION=x.y.z
ARG GEMINI_CLI_VERSION=x.y.z
RUN npm install -g \
    @anthropic-ai/claude-code@${CLAUDE_CODE_VERSION} \
    @openai/codex@${CODEX_VERSION} \
    @google/gemini-cli@${GEMINI_CLI_VERSION}
```

Record the resolved CLI versions in `CHANGELOG.md` for every date-tagged image. This matters because the CLIs are part of the security boundary and behavior model when users run them with permission bypass flags.

### f) Reduce unpinned external build inputs

Current reproducibility gaps:

- NodeSource setup script is fetched with `curl | bash`.
- `test.sh` uses `aquasec/trivy:latest`.
- `test.sh` uses `gcr.io/gcp-runtimes/container-structure-test:latest`.

Preferred direction:

- Pin test tool image tags in `test.sh`.
- Consider installing Node from a pinned upstream artifact or a digest-pinned builder image if release reproducibility becomes a hard requirement.
- Keep date-based image tags and avoid claiming bit-for-bit reproducibility until these inputs are pinned.

---

## 2. `Dockerfile` / scripts: Isolated Agent Homes

Create explicit runtime state roots that are not under `/workspace`:

- `/agent-state/claude`
- `/agent-state/codex`
- `/agent-state/gemini`
- `/agent-state/mcp`
- `/agent-cache`

Ownership should be `agent:agent`.

The first pass can use one Linux user but separate process environments:

- `HOME=/agent-state/claude` when running Claude.
- `HOME=/agent-state/codex` when Claude invokes Codex.
- `HOME=/agent-state/gemini` when Claude invokes Gemini.
- `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_CACHE_HOME`, and tool-specific env vars should point inside the same state root.

This matters because many CLIs and MCP servers treat `$HOME` as their global auth boundary.

### Wrapper approach

Add wrapper scripts in `/usr/local/bin/` (shadowing the npm globals) for helper CLIs. These scripts will ensure that each CLI uses its own isolated state directory while preserving access to the project workspace.

**Example template for `/usr/local/bin/codex`:**
```bash
#!/bin/bash
export HOME="/agent-state/codex"
export XDG_CONFIG_HOME="/agent-state/codex/.config"
export XDG_DATA_HOME="/agent-state/codex/.local/share"
export XDG_CACHE_HOME="/agent-cache/codex"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME"
exec /usr/bin/codex "$@"
```

*Note: The npm-installed binaries are typically in `/usr/bin/` or `/usr/local/bin/`. We will move the original binaries to `/usr/local/lib/agent-cli-bin/` to avoid recursion.*

Implementation nuance:
- Move original binaries to `/usr/local/lib/agent-cli-bin/`.
- Preserve access to `/workspace`.
- Preserve only the API key env vars each wrapper actually needs where practical. If all keys remain globally visible, document this as an intentional trust decision.
- Avoid storing auth under `/workspace`.
- Ensure wrappers are owned by root but executable by agent.

Open question:

- Should `claude` itself also be wrapped by default, or should users explicitly run `claude-isolated`? Default wrapping is safer but can surprise users who expect normal CLI config paths.
- Should provider API keys be injected globally through compose, or loaded through per-tool wrapper env files under `/agent-state/<tool>/env`? Wrapper env files improve compartmentalization, but are a little less convenient for first-run users.

---

## 3. MCP Auth Isolation

MCP servers that authenticate "globally" should run with their own isolated home/config root.

Recommended model:

- Put MCP state under `/agent-state/mcp/<server-name>`.
- Launch each MCP server through a small environment wrapper.
- Mount persistent MCP auth state explicitly from the host or a named Docker volume.

Examples of state boundaries:

- `/agent-state/mcp/github`
- `/agent-state/mcp/playwright`
- `/agent-state/mcp/browser`

Do not share a single MCP home unless the servers intentionally need shared auth.

Add documentation for auth lifecycle:

- How to create an ephemeral auth profile.
- How to persist an auth profile.
- How to rotate/delete an auth profile.
- Which host directory or Docker volume contains tokens.

Security note:

- MCP auth directories are sensitive. They should not be mounted read-write into arbitrary project repos, copied into images, or committed.

---

## 4. `scripts/firewall.sh`: Python & uv Support

First fix inbound SSH. The current firewall sets `INPUT DROP` and only permits loopback plus established traffic, so new SSH connections to the mapped port will fail. Add an explicit inbound rule:

```bash
iptables -A INPUT -p tcp --dport 22 -j ACCEPT
```

Keep this rule narrow. Do not open arbitrary inbound ports by default.

Capability check:

- `NET_ADMIN` and `NET_RAW` are currently granted to the container so the root entrypoint can configure iptables.
- After firewall setup, verify the logged-in `agent` user does not have effective capabilities (`capsh --print` or `/proc/self/status`).
- If the interactive session retains network capabilities, add a capability drop before `sshd` starts or move firewalling to a sidecar/host-level network policy.

Add Python and uv-related egress entries to the `ALLOWED_HOSTS` array. This ensures that `uv` can fetch Python binaries and packages securely.

```bash
# Python package registry
"pypi.org"
"files.pythonhosted.org"
# uv metadata and self-update
"astral.sh"
```

Also consider common development registries as documented optional entries rather than default-open egress:

- `crates.io`, `static.crates.io`, `index.crates.io` for Rust.
- `proxy.golang.org`, `sum.golang.org` for Go.
- Maven/Gradle registries for JVM projects.
- Private git hosts and internal artifact registries.

**Refinement:** Implement `EXTRA_ALLOWED_HOSTS` environment variable support in `firewall.sh` to allow users to add project-specific domains without modifying the image.

Implementation requirements for `EXTRA_ALLOWED_HOSTS`:

- Accept a simple comma-separated hostname list for the first pass.
- Validate hostnames before passing them to resolver commands.
- Keep default ports to 443 and 80 unless a later design explicitly supports host:port entries.
- Document that SSH-based git clones need TCP 22 egress to the selected git host, or users should use HTTPS remotes.

DNS policy decision:

- Current behavior allows DNS to any resolver on UDP/TCP 53. This supports dynamic name resolution but can be abused for data exfiltration.
- Safer default: allow DNS only to Docker's configured resolver from `/etc/resolv.conf`, then resolve allowlisted hosts at startup.
- More permissive fallback: keep open DNS but document it as an accepted tradeoff for compatibility.

---

## 5. `docker-compose.yml`: Persistence & Connectivity

### a) Add optional Docker socket mount

Add a commented-out Docker socket mount under `volumes`. This is an opt-in feature for agents that need to build or run containers.

```yaml
      # Docker socket - opt-in, enables docker builds inside the container.
      # CAUTION: grants near-host-root access; only enable in trusted dev environments.
      # - /var/run/docker.sock:/var/run/docker.sock
```

Do not enable this in the default service. If enabled, document that `--dangerously-skip-permissions` agents can use it to control the host through Docker.

### b) API key injection

The current compose file exports `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, and `GEMINI_API_KEY` to the whole container. Decide and document one of these models:

- Simple model: keep global env vars. This matches the intended multi-agent workflow, but all processes inside the container can read all keys.
- Compartmentalized model: load keys in `claude`/`codex`/`gemini` wrappers from per-tool files or env vars. This reduces accidental cross-tool exposure, but adds setup steps.

Do not bake API keys into images or write them under `/workspace`.

### c) Add state/cache mounts

Add documented mounts for isolated agent state. Prefer **Docker named volumes** for agent state to ensure performance and isolation from the host filesystem, while allowing for persistence across container restarts.

```yaml
volumes:
  agent-state:
  agent-cache:

services:
  ai-dev:
    volumes:
      - .:/workspace
      - agent-state:/agent-state
      - agent-cache:/agent-cache
```

### d) Leave development room intentionally

Avoid over-constraining the default compose profile in ways that block normal builds and tests:

- Do not set `read_only: true` by default unless all required writable paths are mapped (`/tmp`, `/agent-state`, `/agent-cache`, language package caches, browser caches, and project build directories).
- Avoid strict CPU/memory/pids limits in the default example. Document optional limits for users who run many agents concurrently.
- Keep `/workspace` writable because the goal is active coding, test execution, and dependency installation inside the project tree.
- Keep `cap_drop: [ALL]` plus only the firewall-required capabilities. Revisit capabilities if the firewall moves to host-side Docker networking or a proxy.

### e) First-run clarity

The current compose file uses placeholders that are correct for a template but easy to trip over:

- `/path/to/project:/workspace:z` must be replaced before startup.
- `./authorized_keys` must exist and contain the user's public key.
- API key env vars may be empty if the host shell has not exported them.

Add docs or comments showing the minimal first-run sequence:

```bash
cp ~/.ssh/id_ed25519.pub ./authorized_keys
chmod 600 ./authorized_keys
export ANTHROPIC_API_KEY=...
export OPENAI_API_KEY=...
export GEMINI_API_KEY=...
docker compose up -d
ssh agent@localhost -p 2222
```

Do not commit real `authorized_keys` or `.env` files containing secrets.

---

## 6. Agent Autonomy: What Must Not Be Blocked

This section documents capabilities that agents need to work effectively inside the container under `--dangerously-skip-permissions`. Any control that fires during these workflows is wrong.

### Always permitted (no host exposure risk)

- **Localhost services**: Agents running test suites often start databases, mock servers, or HTTP services on `localhost:PORT`. The loopback rule in the firewall already permits this. Verify explicitly.
- **`/tmp` writes**: Language servers, test runners, and tool caches all write to `/tmp`. Keep `/tmp` unrestricted.
- **Global package installs inside the container**: `npm install -g`, `pip install`, `uv tool install` etc. within the container should work. The non-root `agent` user cannot write to `/usr/local/lib/node_modules` without elevated permissions — verify that npm's global prefix is writable by `agent`, or redirect `npm prefix` to `~/.npm-global` in the agent env.
- **Port binding**: Agents writing web applications or running integration tests must be able to bind to arbitrary localhost ports without capability requirements. This requires no special action, but confirm nothing in the compose profile adds a `security_opt` that would break it.
- **Process spawning**: Claude spawns subprocesses (`codex`, `gemini`, shell commands, test runners). No additional controls needed, but the wrapper scripts must not break `$PATH` resolution for commands agents invoke by name.
- **Git operations inside `/workspace`**: Agents commit, branch, and push (if git credentials are mounted). The `harden-shell.sh` clears `GIT_ASKPASS`; ensure this does not break credential helpers that agents legitimately configure inside the container (e.g., for private repo access during a session).

### Requires explicit opt-in (host exposure risk)

- **Docker socket**: Needed for agents that run containers (test databases, build pipelines). Kept as a documented opt-in because it grants near-host-root control. If enabled, agents can call `docker run` to spin up ephemeral test services.
- **SSH-based git egress (TCP 22 to git host)**: Firewall only opens 80/443 by default. Projects using SSH remotes must add the git host to `EXTRA_ALLOWED_HOSTS` with a TCP 22 rule or switch to HTTPS remotes.
- **Browser automation** (Playwright, Puppeteer): Needs `chromium-browser` or similar packages *and* egress to the target sites. This is a project-level concern, not a base image concern. Projects add packages in their derived Dockerfile and add domains to `EXTRA_ALLOWED_HOSTS`. The base image should document this pattern rather than baking in browser binaries.

### Open question: npm global write permissions

The `agent` user (UID 1001) needs to install npm packages globally for some MCP servers and tools. Two options:
- Set `npm config set prefix /home/agent/.npm-global` in the agent env and add to `PATH`. Clean; no ownership issues.
- `chown -R agent:agent /usr/local/lib/node_modules` during image build. Simpler for CLIs but grants broader write access to system paths.

Prefer the prefix approach — it keeps system paths root-owned and is consistent with how `uv` handles its own tool installations.

---

## 7. Extensibility: Building on Top

Projects that need additional runtimes, registries, or MCP dependencies build `FROM karloskarmasing/ai-dev-container:VERSION`. This section defines how that extension model should work.

### 7a. Entrypoint hooks (`scripts/init.d/`)

The current `entrypoint.sh` is monolithic. Refactor it to source scripts from `/usr/local/share/ai-dev-container/init.d/` in sorted order before exec-ing sshd. Derived images drop additional scripts into that directory.

```
/usr/local/share/ai-dev-container/init.d/
  00-firewall.sh     ← current firewall.sh logic
  10-cleanup-loop.sh ← current socket cleanup loop
  # derived images add:
  20-project-deps.sh ← e.g. start a background Postgres for tests
```

Rules for init scripts:
- They run as root (before dropping to agent via sshd). Keep them short and safe.
- They must not write credentials to the image layer; only perform runtime setup.
- They must be idempotent (container restarts must work cleanly).

### 7b. Firewall extension in derived images

Derived images should not fork `firewall.sh`. Instead, they set `EXTRA_ALLOWED_HOSTS` before the firewall runs, or they drop an `init.d` script that appends to the allowlist and re-applies rules.

Document the recommended pattern in `docs/extending.md`:

```dockerfile
FROM karloskarmasing/ai-dev-container:2026-04-22

# Add project-specific egress (resolved at container startup via EXTRA_ALLOWED_HOSTS)
ENV EXTRA_ALLOWED_HOSTS="pypi.org,files.pythonhosted.org,my-private-registry.example.com"
```

For protocols beyond 443/80 (e.g., SSH egress to a private git host), an init.d script is the right hook.

### 7c. Agent state in derived images

`/agent-state` and `/agent-cache` exist in the base image. Derived images may add subdirectories for project-specific MCP servers, but must not change the ownership model (all owned by `agent:agent`).

### 7d. Version pinning discipline

When a project pins `FROM karloskarmasing/ai-dev-container:2026-04-22`, it is taking a snapshot of Node, Python, and all AI CLI versions. Projects should:
- Pin to a date tag, not `:latest`.
- Rebase when a new date version ships security fixes to the AI CLIs or Ubuntu base.
- Keep their own `CHANGELOG.md` entry noting the base image version bump.

The base image `CHANGELOG.md` should always document CLI versions (Claude Code, Codex, Gemini) so downstream consumers know what changed.

### 7e. Access model: plain SSH is primary

Plain SSH (`ssh agent@host -p 2222`) is the primary and default access model. sshd is the only entry point. Any IDE (VS Code Remote SSH, JetBrains Gateway, Cursor, etc.) or script that connects over SSH gets the same session.

Derived images must not replace or disable sshd unless they substitute an equivalent access model and document it explicitly.

**VS Code Remote SSH** is a supported secondary use case. When VS Code forwards its host socket env vars (`VSCODE_IPC_HOOK_CLI`, `GIT_ASKPASS`, etc.) into the container session, the `harden-shell.sh` profile script unsets them, and the socket cleanup loop deletes any socket files created in `/tmp`. These two mechanisms are defense-in-depth for VS Code only — they are silent no-ops for plain SSH sessions. Derived images must not remove them because they are the main protection when a user happens to connect via VS Code.

Derived images may ship a `.devcontainer/devcontainer.json` that points at the project's extended image for VS Code users, but this is optional. The image is fully usable without it.

### 7f. What belongs in the base image vs. derived images

| Concern | Base image | Derived image |
|---|---|---|
| SSH, AI CLIs, Node, Python/uv | Yes | No (inherit) |
| Firewall core logic | Yes | Extend via EXTRA_ALLOWED_HOSTS or init.d |
| Agent state directories | Yes | May add subdirs |
| Language runtimes (Go, Rust, Java, Ruby) | No | Yes |
| Browser automation binaries | No | Yes |
| Project-specific MCP servers | No | Yes |
| Private registry credentials | No | Runtime mount only |
| Project tooling (linters, formatters) | No | Yes (or via uv tool / npx) |

---

## 8. MCP Auth Workflow (Operational Detail)

The existing Section 3 (MCP Auth Isolation) covers the directory model. This section covers the *user-facing workflow* for authenticating MCP servers before handing the container to an agent.

### Problem

Many MCP servers (GitHub, Google Drive, Playwright cloud sync, etc.) require OAuth or token-based authentication. The auth flow is interactive — it opens a browser or prompts for a token. Agents running with `--dangerously-skip-permissions` cannot complete this flow themselves without human intervention.

### Recommended model: pre-auth before agent hand-off

1. User SSHes into the container as `agent`.
2. User manually runs the MCP server's auth command (e.g., `github-mcp auth login`), completing the OAuth flow from their terminal.
3. The resulting token is written to `/agent-state/mcp/<server-name>/` (because the MCP wrapper sets `HOME` to that path).
4. The user disconnects; the agent is then launched and picks up the persisted auth state.

The named Docker volume for `/agent-state` ensures this state survives container restarts.

### Credential lifecycle

- **Create**: User runs the auth command manually once per profile.
- **Persist**: Named Docker volume survives container restarts and `docker compose down/up` cycles (volume is not removed by default).
- **Rotate**: User SSHes in, re-runs the auth command. Old token is overwritten in place.
- **Delete**: `docker volume rm <project>_agent-state` removes all auth state. Document this command in `docs/extending.md`.

### What must not happen

- MCP auth tokens must not land under `/workspace` (they would be visible to, and possibly committed by, the agent).
- MCP auth tokens must not be baked into image layers.
- Multiple MCP servers for different orgs/accounts must use separate paths under `/agent-state/mcp/`.

### Open question: first-run UX

Should the entrypoint emit a warning if `/agent-state/mcp/` contains no subdirectories? That would surface the "you haven't authenticated any MCP servers yet" case without failing hard.

---

## 9. Tests and Verification

Update `tests/structure-test.yml` and/or add runtime tests for the behavior this image relies on:

- SSH remains reachable after `scripts/firewall.sh` applies the default-drop policy.
- Loopback connections (127.0.0.1:any-port) are always permitted for agent-started local services.
- Outbound allowlisted HTTPS works, and non-allowlisted HTTPS fails.
- DNS policy matches the selected decision: restricted resolver only, or explicitly documented open DNS.
- Interactive `agent` SSH sessions do not retain effective `NET_ADMIN`/`NET_RAW` capabilities.
- `uv`, Python, compiler tooling, `jq`, and `ripgrep` are available.
- `/agent-state/{claude,codex,gemini,mcp}` and `/agent-cache` exist and are owned by `agent:agent`.
- `claude`, `codex`, and `gemini` wrappers set distinct `HOME` and `XDG_*` paths and do not write auth/config under `/workspace`.
- CLI versions are pinned and match the versions recorded in `CHANGELOG.md`.
- Test helper images in `test.sh` are pinned to explicit tags rather than `latest`.
- npm global prefix is writable by the `agent` user (or redirected to `~/.npm-global`).
- `sudo` remains absent and the runtime SSH user remains UID/GID 1001.
- Docker socket is absent by default.
- `init.d/` scripts execute in sorted order at container startup.

---

## Finalized Decisions

- **CLI Wrapping:** Wrap `claude`, `codex`, and `gemini` by default. This ensures the "secure by default" posture of the container. The original binaries will be available in `/usr/local/lib/agent-cli-bin/` for advanced use cases.
- **State Persistence:** Use Docker named volumes in the default `docker-compose.yml` for `/agent-state` and `/agent-cache`. This is more robust across different host OSs than bind mounts.
- **Toolchain Scope:** Focus the base image on Node.js and Python (via `uv`). Other languages should be added via project-specific `Dockerfile` extensions or `uvx`/`npx`. Browser automation binaries (Playwright, Puppeteer) are project-level concerns, not base-image concerns.
- **Versioning:** Pin `UV_VERSION`, agent CLI package versions, and Python minor versions (e.g., `3.12`) to make date-tagged releases understandable while allowing for patch-level security updates during builds. Also pin test helper image tags instead of using `latest`.
- **Firewall Flexibility:** Implement `EXTRA_ALLOWED_HOSTS` to avoid "firewall friction" in different network environments. Derived images set this via `ENV`; runtime users set it via `docker-compose.yml` environment block.
- **Inbound Access:** Keep SSH as the default access path, but explicitly allow only inbound TCP 22 in the container firewall.
- **DNS Policy:** Prefer resolver-restricted DNS if it works reliably with Docker networking; otherwise document open DNS as a compatibility tradeoff.
- **Runtime capabilities:** The root entrypoint may use `NET_ADMIN`/`NET_RAW` to install firewall rules, but interactive `agent` sessions must not retain effective network-administration capabilities.
- **API key scope:** Default compose may keep global provider env vars for simplicity, but documentation must call out that this exposes all keys to all container processes. Prefer wrapper-scoped key loading if the setup cost is acceptable.
- **Extensibility entry point:** Refactor `entrypoint.sh` to source `init.d/` scripts in sorted order. Derived images extend runtime behavior by adding scripts to that directory, not by forking `entrypoint.sh`.
- **npm global prefix:** Redirect to `~/.npm-global` (owned by `agent`) so agents can install MCP servers and tools without hitting permission errors on system paths. Add to `PATH` in the agent env.
- **MCP auth model:** Pre-authenticate manually before handing the container to an agent. Auth state lives in named Docker volumes under `/agent-state/mcp/`. Document the create/rotate/delete lifecycle in `docs/extending.md`.
- **Autonomy boundary:** The security model draws the boundary at the container edge (egress firewall, capability drops, non-root user). Inside the container, agents run without artificial restrictions. A restriction that breaks normal coding workflows is wrong.
