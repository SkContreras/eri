#!/usr/bin/env bash
# Run outside the installation directory. Only replace program files.
set -euo pipefail
[[ $# == 4 ]] || exit 2
appdir=$1
archive=$2
manifest=$3
oldpid=$4
[[ $oldpid =~ ^[0-9]+$ && $oldpid -gt 1 ]] || exit 2
[[ $(basename -- "$appdir") == sameeri && -d "$appdir" && ! -L "$appdir" && -f "$appdir/.sameeri-install" ]] || exit 2
parent=$(dirname -- "$appdir")
profile=$parent/sameeri-profile
[[ -d "$profile" && ! -L "$profile" ]] || exit 2
[[ -f "$archive" && -f "$manifest" ]] || exit 2
work=$(dirname -- "$archive")
[[ $work == "$parent"/.sameeri-update.* && ! -L "$work" ]] || exit 2
exec >>"$work/update.log" 2>&1
exec 9>"$parent/.sameeri-update.lock"
flock -n 9 || exit 1
stage=$work/stage
backup=$work/previous
swapped=false
rollback() {
  if [[ -d "$backup" ]]; then
    if [[ -e "$appdir" ]]; then mv -- "$appdir" "$work/failed"; fi
    mv -- "$backup" "$appdir"
  fi
}
trap 'if [[ $swapped == true ]]; then rollback; fi' EXIT
# Require the exact expected manifest and compare the archive bytes.
read -r digest filename extra < "$manifest"
[[ $digest =~ ^[[:xdigit:]]{64}$ && $filename == sameeri-linux-x86_64.tar.gz && -z $extra ]] || exit 1
actual=$(sha256sum -- "$archive")
[[ ${actual%% *} == "${digest,,}" ]] || exit 1
mkdir -- "$stage"
# Python's data filter rejects absolute paths, traversal, devices and unsafe links.
# Require Python >= 3.12, and reject all links to keep the update self-contained.
python3 - "$archive" "$stage" <<'PY'
import sys, tarfile, pathlib
with tarfile.open(sys.argv[1], "r:gz") as tar:
    members = tar.getmembers()
    total = 0
    for m in members:
        p = pathlib.PurePosixPath(m.name)
        if not p.parts or p.parts[0] != "bundle" or p.is_absolute() or ".." in p.parts:
            raise ValueError("Invalid archive path")
        if not (m.isfile() or m.isdir()):
            raise ValueError("Unsupported archive entry")
        total += m.size
        if total > 2 * 1024**3:
            raise ValueError("Bundle exceeds size limit")
    tar.extractall(sys.argv[2], members=members, filter="data")
PY
bundle=$stage/bundle
binary=sameeri
[[ -f "$bundle/$binary" ]] || binary=jiruhub
[[ -f "$bundle/$binary" && -f "$bundle/lib/libapp.so" && -d "$bundle/data/flutter_assets" && -f "$bundle/icon.png" ]] || exit 1
# Preserve only trusted local launcher/control scripts, never profile contents.
for file in launch-sameeri uninstall.sh update-sameeri; do
  [[ -f "$appdir/$file" && ! -L "$appdir/$file" ]] || exit 1
  install -m755 "$appdir/$file" "$bundle/$file"
done
touch "$bundle/.sameeri-install"
chmod 755 "$bundle/$binary"
# Wait for the caller and any other launcher-owned process to exit.
for ((i=0; i<300; i++)); do
  kill -0 "$oldpid" 2>/dev/null || break
  sleep .1
done
! kill -0 "$oldpid" 2>/dev/null || exit 1
# Launcher holds this shared installation lock for its entire lifetime.
exec 8>"$parent/.sameeri-run.lock"
flock -n 8 || exit 1
swapped=true
mv -- "$appdir" "$backup"
mv -- "$bundle" "$appdir"
# Start via launcher, not the raw executable, preserving XDG profile.
flock -u 8
exec 8>&-
"$appdir/launch-sameeri" </dev/null >>"$work/update.log" 2>&1 9>&- &
newpid=$!
sleep 5
if ! kill -0 "$newpid" 2>/dev/null; then
  rollback
  swapped=false
  "$appdir/launch-sameeri" </dev/null >>"$work/update.log" 2>&1 9>&- &
  exit 1
fi
swapped=false
echo "Update installed. Previous program retained at $backup"
