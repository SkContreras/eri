#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
share=${XDG_DATA_HOME:-$HOME/.local/share}
appdir=$share/JiruHub
docs=$(xdg-user-dir DOCUMENTS)
extdir=$docs/jiruhub/extensions
mkdir -p "$appdir" "$extdir" "$share/applications"
cp -a --remove-destination app/. "$appdir/"
active_extensions=(animefenix.vip hentaila.com jiruhublatino jkanime.net mangadex.org tioanime tiohentai)
for extension in "${active_extensions[@]}"; do
  install -m644 "extensions/$extension.js" "$extdir/"
done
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
