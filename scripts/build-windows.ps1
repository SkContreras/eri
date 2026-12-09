$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

if ($env:OS -ne 'Windows_NT' -or
    [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
    throw 'Este script requiere Windows x64.'
}

flutter pub get --enforce-lockfile
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
flutter build windows --release --target-platform=windows-x64 --no-pub --dart-define=SAMEERI_YOUTUBE_APP_ID=com.skcontreras.sameeri
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$release = 'build/windows/x64/runner/Release'
$archive = 'build/windows/sameeri-windows-x86_64.zip'
foreach ($file in @(
    'sameeri.exe', 'flutter_windows.dll', 'isar.dll', 'libmpv-2.dll',
    'quickjs_c_bridge_plugin.dll', 'data/app.so', 'data/icudtl.dat'
)) {
    if (!(Test-Path (Join-Path $release $file) -PathType Leaf)) {
        throw "Falta un archivo del paquete: $file"
    }
}
Copy-Item LICENSE (Join-Path $release 'LICENSE.txt') -Force
$files = Get-ChildItem -LiteralPath $release |
    Where-Object { $_.Extension -notin '.pdb', '.lib', '.exp', '.ilk' }
Compress-Archive -LiteralPath $files.FullName -DestinationPath $archive -Force
$hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  $(Split-Path $archive -Leaf)" | Set-Content -LiteralPath "$archive.sha256" -Encoding ascii
