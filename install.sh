#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"

for cmd in xdg-user-dir install cp chmod mkdir rm flock; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Missing dependency: $cmd" >&2; exit 1; }
done
share=${XDG_DATA_HOME:-$HOME/.local/share}
appdir=$share/sameeri
profile=$share/sameeri-profile
desktop=$share/applications/com.skcontreras.sameeri.desktop
legacy_desktop=$share/applications/sameeri.desktop
active_extensions=(animeav1.com animed23.com animefenix.vip animeflv.at animex.one animeyt.cc hentaila.com inmanga.com jiruhublatino jkanime.net katanime.net kotomare.com mangadex.org mangakatana.com mangalovers.josenunez.cl otakuria.com otakuria.dragontranslation.org otakuria.es.xkcd.com otakuria.imperiomanhua.com otakuria.inventariooculto.com otakuria.lector-mangas.lat otakuria.lectorhades.latamtoon.com otakuria.lectortaurus.com otakuria.legionscans.com otakuria.m440.in otakuria.mangalect.org otakuria.manhuako.net otakuria.marmota.me otakuria.monopolymanhua.com otakuria.plotnofansub.com otakuria.ragnarokscanlation.org otakuria.scan-inmortal.com otakuria.spanish.seraphic-deviltry.com otakuria.uchuujinmangas.com otakuria.undertranslations.com otakuria.visor.chifa-tong.online otakuria.www.dragonball-multiverse.com otakuria.www.webtoons.com otakuria.yuri-online.com tioanime tiohentai)
bundle=${1:-app}
[[ $# -le 1 ]] || { echo 'Usage: ./install.sh [bundle-directory]' >&2; exit 1; }

[[ -f assets/icon/sameeri.png ]] || { echo "Missing Sameeri icon" >&2; exit 1; }
binary=sameeri
[[ -f "$bundle/$binary" ]] || binary=jiruhub
[[ -f "$bundle/$binary" && -d "$bundle/lib" && -d "$bundle/data" ]] || { echo "Incomplete application bundle" >&2; exit 1; }
for extension in "${active_extensions[@]}"; do
  [[ -f extensions/$extension.js ]] || { echo "Missing extension: $extension" >&2; exit 1; }
  # Recent builds include the checked catalogue. Refuse a mixed update kit
  # before changing the installed app or touching an existing profile.
  if [[ -f "$bundle/data/flutter_assets/index.json" ]]; then
    cmp -s -- "extensions/$extension.js" "$bundle/data/flutter_assets/extensions/$extension.js" ||
      { echo "Extension differs from the application bundle: $extension" >&2; exit 1; }
  fi
done
for dir in "$appdir" "$profile"; do
  [[ ! -L "$dir" ]] || { echo "Refusing symlink: $dir" >&2; exit 1; }
done
[[ ! -e "$appdir" || -f "$appdir/.sameeri-install" ]] || { echo "Refusing to overwrite unrecognized directory: $appdir" >&2; exit 1; }
mkdir -p -- "$appdir" "$profile/config" "$profile/documents/jiruhub/extensions" "$profile/cache" "$profile/data" "$share/applications"
touch "$appdir/.sameeri-install"
cp -a --remove-destination "$bundle/." "$appdir/"
install -m644 assets/icon/sameeri.png "$appdir/icon.png"
chmod 755 "$appdir/$binary"
if [[ "$binary" == sameeri ]]; then rm -f -- "$appdir/jiruhub"; fi
install -m755 launch-sameeri.sh "$appdir/launch-sameeri"
install -m755 uninstall.sh "$appdir/uninstall.sh"
install -m755 update-sameeri.sh "$appdir/update-sameeri"

# Isolate the legacy binary's XDG documents, configuration and cache.
escaped=${profile//\\/\\\\}
escaped=${escaped//\"/\\\"}
escaped=${escaped//\$/\\\$}
escaped=${escaped//\`/\\\`}
printf 'XDG_DOCUMENTS_DIR="%s/documents"\n' "$escaped" > "$profile/config/user-dirs.dirs"
[[ $(XDG_CONFIG_HOME="$profile/config" xdg-user-dir DOCUMENTS) == "$profile/documents" ]] || { echo "Unable to configure isolated documents directory" >&2; exit 1; }
for extension in "${active_extensions[@]}"; do
  # Extra manga sources are available from the bundled repository on demand.
  case "$extension" in
    otakuria.*|mangakatana.com|inmanga.com|mangalovers.josenunez.cl) continue ;;
  esac
  [[ -e "$profile/documents/jiruhub/extensions/$extension.js" ]] || install -m644 "extensions/$extension.js" "$profile/documents/jiruhub/extensions/"
done

# Desktop entries have two distinct escaping layers: Exec argument quoting
# followed by the general desktop-entry string encoding.
desktop_string() {
  local value=$1
  value=${value//\\/\\\\}
  value=${value//$'\n'/\\n}
  value=${value//$'\r'/\\r}
  value=${value//$'\t'/\\t}
  printf '%s' "$value"
}
desktop_exec() {
  local value=$1
  value=${value//\\/\\\\}
  value=${value//\"/\\\"}
  value=${value//\$/\\\$}
  value=${value//\`/\\\`}
  value=${value//%/%%}
  desktop_string "\"$value\""
}
mkdir -p -- "$share/applications"
cat > "$desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=サメeri
Exec=$(desktop_exec "$appdir/launch-sameeri") %u
MimeType=x-scheme-handler/sameeri;
Icon=$(desktop_string "$appdir/icon.png")
Terminal=false
Categories=AudioVideo;Player;Network;
StartupWMClass=sameeri
DESKTOP
# Remove the previous shortcut only after writing the replacement.
rm -f -- "$legacy_desktop"
if command -v update-desktop-database >/dev/null; then
  update-desktop-database "$share/applications" || true
fi
if command -v xdg-mime >/dev/null && [[ -z "$(xdg-mime query default x-scheme-handler/sameeri 2>/dev/null)" ]]; then
  xdg-mime default com.skcontreras.sameeri.desktop x-scheme-handler/sameeri || true
fi
echo "Installed サメeri in $appdir"
echo "Original JiruHub paths were not modified."
echo "Uninstall: $appdir/uninstall.sh"
