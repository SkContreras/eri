#!/usr/bin/env bash
set -euo pipefail
appdir=$(cd -- "$(dirname -- "$0")" && pwd)
profile=$(dirname -- "$appdir")/sameeri-profile
export XDG_CONFIG_HOME="$profile/config"
export XDG_CACHE_HOME="$profile/cache"
export XDG_DATA_HOME="$profile/data"
export XDG_STATE_HOME="$profile/state"
mkdir -p -- "$XDG_STATE_HOME"
# Fail closed rather than falling back to the original Documents directory.
command -v xdg-user-dir >/dev/null 2>&1 || { echo "Missing xdg-user-dir" >&2; exit 1; }
[[ $(xdg-user-dir DOCUMENTS) == "$profile/documents" ]] || { echo "Invalid isolated documents directory" >&2; exit 1; }
exec "$appdir/jiruhub" "$@"
