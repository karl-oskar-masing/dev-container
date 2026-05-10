# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Purpose

Versioned base image for AI-driven development, published to Docker Hub as `karloskarmasing/ai-dev-container:<YYYY-MM-DD>`. Projects `docker exec` into a running container and work inside `/workspace`. Projects extend this image by layering their own dependencies on top.

## Commands

```bash
./test.sh        # lint → misconfig scan → build → CVE scan → structure tests
./build-push.sh  # build + push :VERSION and :latest to Docker Hub
```

All test tooling (hadolint, trivy, container-structure-test) runs via Docker — no local installs needed beyond Docker itself.

## Releasing a new version

1. Make changes to `Dockerfile` and/or `scripts/`
2. Update `VERSION` in **both** `build-push.sh` and `test.sh` to the new date
3. Add a `## [YYYY-MM-DD]` entry to `CHANGELOG.md`
4. Run `./build-push.sh`
5. `git tag v<YYYY-MM-DD> && git push origin v<YYYY-MM-DD>`

## Architecture

The image is a hardened dev sandbox you `docker exec` into. The entrypoint (`scripts/entrypoint.sh`) runs the egress firewall, starts a background loop purging VS Code IPC/Git sockets from `/tmp` every 30 s, then drops `NET_ADMIN`/`NET_RAW` from the bounding capability set and `exec`s `sleep infinity` (with `init: true` in compose for zombie reaping).

**Egress firewall** (`scripts/firewall.sh`): iptables default-deny on all chains. Allowed egress is an explicit domain allowlist (AI APIs, GitHub, npm) resolved at container startup — dynamic resolution is intentional because cloud API IPs aren't static. IPv6 is fully blocked via `ip6tables` to prevent bypass.

**Shell hardening** (`scripts/harden-shell.sh`): sourced on every login via `/etc/profile.d/99-harden.sh`. Unsets VS Code IPC env vars so an agent cannot use a forwarded VS Code socket to escape the container.

**Runtime security** (`docker-compose.yml`): `cap_drop: ALL` with only `NET_ADMIN`/`NET_RAW` re-added (needed by iptables), `no-new-privileges:true`, API keys injected from host env only. After the firewall runs, the entrypoint drops those caps from the bounding set — no `docker exec` session can raise them.

**Non-root agent user**: UID/GID 1001, `sudo` removed entirely from the image.
