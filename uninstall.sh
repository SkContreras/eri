#!/usr/bin/env bash
set -euo pipefail
share=${XDG_DATA_HOME:-$HOME/.local/share}
appdir=$share/sameeri
profile=$share/sameeri-profile
desktop=$share/applications/com.skcontreras.sameeri.desktop
legacy_desktop=$share/applications/sameeri.desktop
case "${1:-}" in
  "") purge=false ;;
  --purge) purge=true ;;
  *) echo "Usage: $0 [--purge]" >&2; exit 2 ;;
esac
[[ ! -L "$appdir" && ! -L "$profile" ]] || { echo "Refusing symlinked installation" >&2; exit 1; }
if [[ -e "$appdir" && ! -f "$appdir/.sameeri-install" ]]; then
  echo "Refusing to remove unrecognized directory: $appdir" >&2; exit 1
fi
if [[ -f "$appdir/.sameeri-install" ]]; then
  rm -rf -- "$appdir"
fi
rm -f -- "$desktop" "$legacy_desktop"
if command -v update-desktop-database >/dev/null; then
  update-desktop-database "$share/applications" || true
fi
if $purge; then
  rm -rf -- "$profile"
else
  echo "Profile preserved: $profile"
fi
echo "サメeri uninstalled. Original JiruHub was not removed."
