#!/bin/bash
set -euo pipefail

INIT_D="/usr/local/share/ai-dev-container/init.d"

# Source init.d scripts in sorted order.
# Scripts run as root before the container settles; they may background subprocesses.
for _script in $(find "$INIT_D" -maxdepth 1 -name "*.sh" | sort); do
    # shellcheck disable=SC1090
    . "$_script"
done

# Firewall is configured; drop NET_ADMIN and NET_RAW from the bounding set.
# No subsequent process (including docker exec sessions) can raise these caps.
exec capsh --drop=cap_net_admin,cap_net_raw -- -c 'exec sleep infinity'
