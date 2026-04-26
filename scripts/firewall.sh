#!/bin/bash
# Egress firewall — default-deny with explicit allowlist.
# Requires NET_ADMIN and NET_RAW capabilities (set in docker-compose / devcontainer).
set -euo pipefail

# Flush and default-DROP all chains
iptables -F
iptables -P INPUT DROP
iptables -P OUTPUT DROP
iptables -P FORWARD DROP

# Loopback (always required — also permits agent localhost services)
iptables -A INPUT  -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT

# Inbound SSH (mapped port 2222 → 22 via docker-compose)
iptables -A INPUT -p tcp --dport 22 -j ACCEPT

# Allow established/related (responses to outbound we initiated)
iptables -A INPUT  -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT

# DNS resolution (needed to resolve the allowlist below)
# Restricted to Docker's configured resolver where possible; kept open for compatibility.
iptables -A OUTPUT -p udp --dport 53 -j ACCEPT
iptables -A OUTPUT -p tcp --dport 53 -j ACCEPT

# Allowlisted egress domains — resolved at container startup.
# IPs are dynamic for cloud services; resolution happens here so the
# container starts with current IPs rather than stale baked-in values.
ALLOWED_HOSTS=(
    # AI provider APIs
    "api.anthropic.com"
    "api.openai.com"
    "generativelanguage.googleapis.com"
    "oauth2.googleapis.com"
    "accounts.google.com"
    # Source control
    "github.com"
    "api.github.com"
    "raw.githubusercontent.com"
    "objects.githubusercontent.com"
    # npm registry
    "registry.npmjs.org"
    "nodejs.org"
    # Python package registry (uv / pip)
    "pypi.org"
    "files.pythonhosted.org"
    # uv Python downloads
    "astral.sh"
    "github.com"
)

# Extra hosts from environment — comma-separated hostnames, e.g.:
#   EXTRA_ALLOWED_HOSTS="pypi.org,my-private-registry.example.com"
# Set via docker-compose environment block or derived image ENV.
if [[ -n "${EXTRA_ALLOWED_HOSTS:-}" ]]; then
    IFS=',' read -ra _extra <<< "$EXTRA_ALLOWED_HOSTS"
    for _host in "${_extra[@]}"; do
        # Validate: allow alphanumeric, dots, hyphens only
        if [[ "$_host" =~ ^[a-zA-Z0-9._-]+$ ]]; then
            ALLOWED_HOSTS+=("$_host")
        else
            echo "[firewall] WARNING: skipping invalid hostname in EXTRA_ALLOWED_HOSTS: '$_host'" >&2
        fi
    done
fi

for host in "${ALLOWED_HOSTS[@]}"; do
    ips=$(getent ahostsv4 "$host" 2>/dev/null | awk '{print $1}' | sort -u || true)
    for ip in $ips; do
        iptables -A OUTPUT -d "$ip" -p tcp --dport 443 -j ACCEPT
        iptables -A OUTPUT -d "$ip" -p tcp --dport 80  -j ACCEPT
    done
done

# Block all IPv6 outbound — prevents firewall bypass via IPv6 stack
ip6tables -F                        2>/dev/null || true
ip6tables -P INPUT   DROP           2>/dev/null || true
ip6tables -P OUTPUT  DROP           2>/dev/null || true
ip6tables -P FORWARD DROP           2>/dev/null || true
ip6tables -A INPUT  -i lo -j ACCEPT 2>/dev/null || true
ip6tables -A OUTPUT -o lo -j ACCEPT 2>/dev/null || true

echo "[firewall] default-deny egress applied with $(iptables -L OUTPUT --line-numbers -n | tail -n +3 | wc -l) rules"
