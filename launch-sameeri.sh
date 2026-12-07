#!/usr/bin/env bash
set -euo pipefail
appdir=$(cd -- "$(dirname -- "$0")" && pwd)
profile=$(dirname -- "$appdir")/sameeri-profile
# Preserve the desktop environment for external applications only.
for variable in XDG_CONFIG_HOME XDG_CACHE_HOME XDG_DATA_HOME XDG_STATE_HOME; do
  original="SAMEERI_ORIGINAL_${variable}"
  unset "$original"
  if [[ -v "$variable" ]]; then
    export "$original=${!variable}"
  fi
done
export SAMEERI_XDG_ISOLATED=1
export XDG_CONFIG_HOME="$profile/config"
export XDG_CACHE_HOME="$profile/cache"
export XDG_DATA_HOME="$profile/data"
export XDG_STATE_HOME="$profile/state"
mkdir -p -- "$XDG_STATE_HOME"
# Fail closed rather than falling back to the original Documents directory.
command -v xdg-user-dir >/dev/null 2>&1 || { echo "Missing xdg-user-dir" >&2; exit 1; }
[[ $(xdg-user-dir DOCUMENTS) == "$profile/documents" ]] || { echo "Invalid isolated documents directory" >&2; exit 1; }
command -v flock >/dev/null 2>&1 || { echo "Missing flock" >&2; exit 1; }
exec 8>"$(dirname -- "$appdir")/.sameeri-run.lock"
flock -s 8
binary=$appdir/sameeri
[[ -x "$binary" ]] || binary=$appdir/jiruhub
exec "$binary" "$@"
