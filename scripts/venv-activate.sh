#!/bin/bash
# Auto-activate the container-local venv for login shells, so `python`/`pip`
# resolve to it without ceremony. Sourced via /etc/profile.d/zz-venv.sh.
# The venv is created by `mkvenv` (or `uv sync`) at $UV_PROJECT_ENVIRONMENT.
# Agent user only; no-op until the venv exists.
if [ "$(id -u)" = "1001" ]; then
    _ts_venv="${UV_PROJECT_ENVIRONMENT:-/home/agent/.venv}"
    if [ -z "${VIRTUAL_ENV:-}" ] && [ -f "$_ts_venv/bin/activate" ]; then
        # shellcheck disable=SC1090
        . "$_ts_venv/bin/activate"
    fi
    unset _ts_venv
fi
