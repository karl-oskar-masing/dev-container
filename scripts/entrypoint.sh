#!/bin/bash
set -euo pipefail

INIT_D="/usr/local/share/ai-dev-container/init.d"

# Source init.d scripts in sorted order.
# Scripts run as root before the container settles; they may background subprocesses.
for _script in $(find "$INIT_D" -maxdepth 1 -name "*.sh" | sort); do
    # shellcheck disable=SC1090
    . "$_script"
done

# Firewall is configured; drop NET_ADMIN/NET_RAW (and SETPCAP itself, last) from
# the bounding set so no later process — including docker exec sessions — can
# raise them. Dropping from the bounding set needs CAP_SETPCAP; if the runtime
# doesn't grant it (some hardened hosts), warn and continue rather than
# crash-loop. capsh execs the inner command on success, so we only fall through
# the `if` when capsh failed before exec.
if capsh --drop=cap_net_admin,cap_net_raw,cap_setpcap -- -c 'exec sleep infinity'; then
    :  # unreachable: capsh exec'd sleep infinity
else
    echo "[entrypoint] WARNING: could not shrink the capability bounding set (CAP_SETPCAP unavailable) — docker exec sessions may retain NET_ADMIN/NET_RAW" >&2
    exec sleep infinity
fi
