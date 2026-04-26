#!/bin/bash
# VS Code IPC socket hardening — sourced for every login shell via /etc/profile.d.
# Prevents agents from abusing VS Code host-bridge sockets to escape the container.

unset VSCODE_IPC_HOOK_CLI
unset VSCODE_GIT_ASKPASS_NODE
unset VSCODE_GIT_ASKPASS_EXTRA_ARGS
unset VSCODE_GIT_ASKPASS_MAIN
unset VSCODE_GIT_IPC_HANDLE
unset GIT_ASKPASS
unset ELECTRON_RUN_AS_NODE

# npm global prefix — redirect to agent home so `npm install -g` works without root.
# Only applies to the non-root agent user (UID 1001).
if [ "$(id -u)" = "1001" ]; then
    export NPM_CONFIG_PREFIX="$HOME/.npm-global"
    export PATH="$HOME/.npm-global/bin:$PATH"
fi
