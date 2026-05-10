#!/bin/bash
# Apply the egress firewall (default-deny + allowlist). Some container runtimes
# won't let iptables manage the filter table even with NET_ADMIN+NET_RAW (e.g.
# restrictive AppArmor/seccomp on the host) — in that case warn and continue
# rather than crash the container, which then runs with unrestricted egress.
if /usr/local/share/ai-dev-container/firewall.sh; then
    echo "[firewall] egress allowlist active"
else
    echo "[firewall] WARNING: iptables failed — egress firewall is NOT active; outbound traffic is unrestricted" >&2
    echo "[firewall] Don't run untrusted code with --dangerously-skip-permissions in this state." >&2
fi
