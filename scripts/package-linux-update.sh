#!/usr/bin/env bash
# Run after scripts/build-release.sh. Package only the freshly built bundle.
set -euo pipefail
cd -- "$(dirname -- "$0")/.."

fail() { echo "$*" >&2; exit 1; }
[[ $# -eq 0 ]] || fail 'Uso: bash scripts/package-linux-update.sh'
[[ $(uname -s) == Linux && $(uname -m) == x86_64 ]] ||
  fail 'Este script requiere Linux x86-64.'

for cmd in tar gzip sha256sum install cp mktemp sed rm mv; do
  command -v "$cmd" >/dev/null 2>&1 || fail "Falta la herramienta: $cmd"
done

release_dir=build/linux/x64/release
bundle=$release_dir/bundle
archive=sameeri-linux-update-kit.tar.gz
[[ -d "$bundle" && ! -L "$bundle" ]] ||
  fail 'No existe el bundle de release. Ejecuta primero bash scripts/build-release.sh.'
binary=sameeri
[[ -f "$bundle/$binary" ]] || binary=jiruhub
for file in "$binary" lib/libapp.so lib/libflutter_linux_gtk.so \
    data/icudtl.dat data/flutter_assets/AssetManifest.bin icon.png; do
  [[ -f "$bundle/$file" && -s "$bundle/$file" ]] ||
    fail "Bundle incompleto: falta $file. Vuelve a compilar el release."
done
[[ -x "$bundle/$binary" ]] || fail "El ejecutable del bundle no tiene permiso de ejecución: $binary"

support_scripts=(install.sh launch-sameeri.sh update-sameeri.sh uninstall.sh)
for file in "${support_scripts[@]}"; do
  [[ -f "$file" && -s "$file" ]] || fail "Falta el script de instalación: $file"
  bash -n "$file"
done
[[ -s assets/icon/sameeri.png ]] || fail 'Falta assets/icon/sameeri.png'
[[ -s LICENSE ]] || fail 'Falta LICENSE'

# Read the installer's existing declaration without executing the installer or
# maintaining another extension list. Reject unsupported declaration syntax.
mapfile -t extension_lists < <(sed -n 's/^active_extensions=(\([^)]*\))$/\1/p' install.sh)
[[ ${#extension_lists[@]} -eq 1 && -n ${extension_lists[0]} ]] ||
  fail 'No se pudo leer la lista active_extensions de install.sh.'
read -r -a active_extensions <<< "${extension_lists[0]}"
for extension in "${active_extensions[@]}"; do
  [[ $extension =~ ^[[:alnum:]_.-]+$ ]] || fail 'Formato de extensión no reconocido en install.sh.'
  [[ -f "extensions/$extension.js" && -s "extensions/$extension.js" ]] ||
    fail "Falta la extensión requerida por install.sh: $extension"
done

work=$(mktemp -d "$release_dir/.sameeri-update-kit.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
kit=$work/sameeri-update
install -d "$kit/assets/icon" "$kit/extensions"
# Materialize library symlinks and include build-info.json if the build supplies
# it. Never read app/ or copy any installed user profile into the archive.
cp -aL -- "$bundle" "$kit/bundle"
for file in "${support_scripts[@]}"; do
  install -m755 -- "$file" "$kit/$file"
done
install -m644 assets/icon/sameeri.png "$kit/assets/icon/sameeri.png"
install -m644 LICENSE "$kit/LICENSE"
for extension in "${active_extensions[@]}"; do
  install -m644 -- "extensions/$extension.js" "$kit/extensions/"
done

cat > "$kit/install-update.sh" <<'WRAPPER'
#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
exec bash install.sh bundle
WRAPPER
chmod 755 "$kit/install-update.sh"
bash -n "$kit/install-update.sh"

cat > "$kit/LEEME.txt" <<'README'
サメeri — kit de instalación/actualización para Linux x86-64

1. Cierra サメeri antes de instalar o actualizar.
2. Usa el mismo usuario y el mismo XDG_DATA_HOME que en tu instalación actual.
   Ejecuta el instalador desde una terminal normal del escritorio, sin sudo.
3. Desde esta carpeta sameeri-update ejecuta:

     bash install.sh bundle

   El acceso directo bash install-update.sh ejecuta exactamente ese comando.
4. Abre サメeri con el acceso directo del escritorio o con su launcher instalado.

Antes de extraer el kit, comprueba su integridad desde la carpeta de descarga:

  sha256sum -c sameeri-linux-update-kit.tar.gz.sha256
  tar -xzf sameeri-linux-update-kit.tar.gz
  cd sameeri-update

Se usa el instalador existente: instala los archivos del programa en
${XDG_DATA_HOME:-$HOME/.local/share}/sameeri y conserva el perfil hermano
sameeri-profile. No borra favoritos, historial, ajustes ni extensiones del
perfil. Las extensiones incluidas solo se instalan cuando aún no existen allí.
El perfil de una instalación JiruHub distinta no se migra mediante este kit.

Necesitas Linux x86-64 y las bibliotecas nativas del programa, entre ellas
GTK 3, libmpv y WebKitGTK 4.1. El kit no instala paquetes del sistema ni contiene
una distribución Linux completa. También requiere Bash, coreutils,
xdg-user-dir (xdg-user-dirs) y flock (util-linux).

En Arch Linux, las dependencias de ejecución incluyen gtk3, mpv,
webkit2gtk-4.1, libepoxy, xdg-user-dirs y util-linux. Para los formatos multimedia
de WebKit también se necesitan gst-plugins-good y gst-libav. El actualizador
integrado requiere además Python 3.12 o posterior, tar y sha256sum.

Este kit se genera a partir de build/linux/x64/release/bundle después de
scripts/build-release.sh. No utiliza el app/ histórico del repositorio.
Si la compilación incluye metadatos, se conservan en bundle/build-info.json.
README

# A standalone kit has one root directory and no archive links. Keep the normal
# bundle-only updater artifact from build-release.sh separate and unchanged.
(
  cd -- "$work"
  tar --dereference --hard-dereference -czf "$archive" sameeri-update
  sha256sum "$archive" > "$archive.sha256"
  sha256sum --check --status "$archive.sha256"
)
mv -f -- "$work/$archive" "$release_dir/$archive"
mv -f -- "$work/$archive.sha256" "$release_dir/$archive.sha256"
echo "Kit Linux: $release_dir/$archive"
echo "Checksum: $release_dir/$archive.sha256"
