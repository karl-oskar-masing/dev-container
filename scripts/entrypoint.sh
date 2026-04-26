#!/bin/bash
set -euo pipefail

INIT_D="/usr/local/share/ai-dev-container/init.d"

# Source init.d scripts in sorted order.
# Scripts run as root before sshd starts; they may background subprocesses.
for _script in $(find "$INIT_D" -maxdepth 1 -name "*.sh" | sort); do
    # shellcheck disable=SC1090
    . "$_script"
done

exec /usr/sbin/sshd -D -e
