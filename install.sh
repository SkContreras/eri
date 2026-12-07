#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"

for cmd in xdg-user-dir install cp chmod mkdir; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Missing dependency: $cmd" >&2; exit 1; }
done
share=${XDG_DATA_HOME:-$HOME/.local/share}
appdir=$share/sameeri
profile=$share/sameeri-profile
desktop=$share/applications/sameeri.desktop
active_extensions=(animefenix.vip hentaila.com jiruhublatino jkanime.net mangadex.org tioanime tiohentai)
bundle=${1:-app}
[[ $# -le 1 ]] || { echo 'Usage: ./install.sh [bundle-directory]' >&2; exit 1; }

[[ -f "$bundle/jiruhub" && -d "$bundle/lib" && -d "$bundle/data" ]] || { echo "Incomplete application bundle" >&2; exit 1; }
for extension in "${active_extensions[@]}"; do
  [[ -f extensions/$extension.js ]] || { echo "Missing extension: $extension" >&2; exit 1; }
done
for dir in "$appdir" "$profile"; do
  [[ ! -L "$dir" ]] || { echo "Refusing symlink: $dir" >&2; exit 1; }
done
[[ ! -e "$appdir" || -f "$appdir/.sameeri-install" ]] || { echo "Refusing to overwrite unrecognized directory: $appdir" >&2; exit 1; }
mkdir -p -- "$appdir" "$profile/config" "$profile/documents/jiruhub/extensions" "$profile/cache" "$profile/data" "$share/applications"
touch "$appdir/.sameeri-install"
cp -a --remove-destination "$bundle/." "$appdir/"
if [[ ! -f "$bundle/icon.png" ]]; then
  install -m644 assets/icon/logo.png "$appdir/icon.png"
fi
chmod 755 "$appdir/jiruhub"
install -m755 launch-sameeri.sh "$appdir/launch-sameeri"
install -m755 uninstall.sh "$appdir/uninstall.sh"

# Isolate the legacy binary's XDG documents, configuration and cache.
escaped=${profile//\\/\\\\}
escaped=${escaped//\"/\\\"}
escaped=${escaped//\$/\\\$}
escaped=${escaped//\`/\\\`}
printf 'XDG_DOCUMENTS_DIR="%s/documents"\n' "$escaped" > "$profile/config/user-dirs.dirs"
[[ $(XDG_CONFIG_HOME="$profile/config" xdg-user-dir DOCUMENTS) == "$profile/documents" ]] || { echo "Unable to configure isolated documents directory" >&2; exit 1; }
for extension in "${active_extensions[@]}"; do
  install -m644 "extensions/$extension.js" "$profile/documents/jiruhub/extensions/"
done

# Desktop entry Exec uses its own quoting and percent escaping.
execpath=$appdir/launch-sameeri
execpath=${execpath//\\/\\\\}
execpath=${execpath//\"/\\\"}
execpath=${execpath//\$/\\\$}
execpath=${execpath//\`/\\\`}
execpath=${execpath//%/%%}
execpath=${execpath//\\/\\\\}
cat > "$desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=サメeri
Exec="$execpath"
Icon=$appdir/icon.png
Terminal=false
Categories=AudioVideo;Player;Network;
StartupWMClass=jiruhub
DESKTOP
echo "Installed サメeri in $appdir"
echo "Original JiruHub paths were not modified."
echo "Uninstall: $appdir/uninstall.sh"
