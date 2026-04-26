#!/bin/bash
# Continuously purge VS Code IPC and Git sockets to prevent host escape
(while true; do
    find /tmp -maxdepth 2 \
        \( -name "vscode-ipc-*.sock" -o -name "vscode-git-*.sock" \) \
        -delete 2>/dev/null
    sleep 30
done) &
