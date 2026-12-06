#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
share=${XDG_DATA_HOME:-$HOME/.local/share}
appdir=$share/JiruHub
docs=$(xdg-user-dir DOCUMENTS)
extdir=$docs/jiruhub/extensions
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
base=https://raw.githubusercontent.com/jephersonRD/JiruHub/b0f8718c54e1e99694004c5391faaa86debc047f/extensions
cp extensions/jiruhublatino.js "$stage/"
for name in animepahe.ru mangadex.org tioanime; do
  curl -fsSL "$base/$name.js" -o "$stage/$name.js"
  sed -i 's/\r$//' "$stage/$name.js"
  if [[ -f extensions/$name.js.patch ]]; then
    patch --silent "$stage/$name.js" < "extensions/$name.js.patch"
  fi
done
mkdir -p "$appdir" "$extdir" "$share/applications"
cp -a --remove-destination app/. "$appdir/"
install -m644 "$stage"/*.js "$extdir/"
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
