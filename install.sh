#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
share=${XDG_DATA_HOME:-$HOME/.local/share}
appdir=$share/JiruHub
docs=$(xdg-user-dir DOCUMENTS)
extdir=$docs/jiruhub/extensions
mkdir -p "$appdir" "$extdir" "$share/applications"
cp -a --remove-destination app/. "$appdir/"
install -m644 extensions/*.js "$extdir/"
cat > "$share/applications/jiruhub.desktop" <<DESKTOP
[Desktop Entry]
Name=サメeri
Exec="$appdir/jiruhub"
Icon=$appdir/icon.png
Terminal=false
Type=Application
Categories=AudioVideo;Player;Network;
StartupWMClass=jiruhub
DESKTOP
