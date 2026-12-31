param([switch] $MicrosoftStore, [switch] $WithMega)
if ($WithMega -and $MicrosoftStore) { throw "MEGA is desktop-only." }
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

if ($env:OS -ne 'Windows_NT' -or
    [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
    throw 'Este script requiere Windows x64.'
}

flutter pub get --enforce-lockfile
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$defines = @('--dart-define=SAMEERI_YOUTUBE_APP_ID=com.skcontreras.sameeri')
if ($MicrosoftStore) {
    if ((Test-Path 'extensions') -or (Test-Path 'index.json') -or (Test-Path 'assets/desktop') -or
        !(Test-Path 'assets/news.json') -or (Test-Path 'build/windows/x64/runner/Release')) {
        throw 'Usa una carpeta nueva generada por store/stage_store.py.'
    }
    $defines += '--dart-define=ERI_MICROSOFT_STORE=true'
}
flutter build windows --release --no-pub --verbose @defines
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
if ($WithMega) {
    & "$PSScriptRoot/build-mega.ps1"
    Copy-Item "build/mega/bin/*" $release -Force
} elseif (Test-Path "$release/eri-mega.exe") {
    throw "Use a clean build directory to exclude MEGA."
}
Copy-Item LICENSE (Join-Path $release 'LICENSE.txt') -Force

if ($MicrosoftStore) {
    $archive = 'build/windows/sameeri-store-windows-x86_64.zip'
    $info = [ordered]@{
        application = 'Sameeri'
        edition = 'store-generic'
        version = [regex]::Match((Get-Content pubspec.yaml -Raw), '(?m)^version:\s*(\S+)').Groups[1].Value
        source_commit = $env:GITHUB_SHA
        source_branch = $env:GITHUB_REF_NAME
        flutter = (Get-Content .fvmrc -Raw | ConvertFrom-Json).flutter
        platform = 'windows-x64'
        build_utc = [DateTime]::UtcNow.ToString('o')
    }
    $info | ConvertTo-Json | Set-Content "$release/build-info.json" -Encoding utf8
}

# The two builds share branding, never a release directory.
Add-Type -AssemblyName System.Drawing
$assets = New-Item -Type Directory -Path (Join-Path $release 'Assets') -Force
$icon = [Drawing.Image]::FromFile((Resolve-Path 'assets/icon/sameeri.png').Path)
try {
    $logos = @{ 'Square150x150Logo.png' = 150; 'Square44x44Logo.png' = 44; 'StoreLogo.png' = 50 }
    foreach ($name in $logos.Keys) {
        $size = $logos[$name]
        $bitmap = [Drawing.Bitmap]::new($size, $size)
        try {
            $graphics = [Drawing.Graphics]::FromImage($bitmap)
            try {
                $graphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                $graphics.DrawImage($icon, 0, 0, $size, $size)
            } finally { $graphics.Dispose() }
            $bitmap.Save((Join-Path $assets.FullName $name), [Drawing.Imaging.ImageFormat]::Png)
        } finally { $bitmap.Dispose() }
    }
} finally { $icon.Dispose() }

$files = Get-ChildItem -LiteralPath $release |
    Where-Object { $_.Extension -notin '.pdb', '.lib', '.exp', '.ilk' }
Compress-Archive -LiteralPath $files.FullName -DestinationPath $archive -Force
$hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  $(Split-Path $archive -Leaf)" | Set-Content -LiteralPath "$archive.sha256" -Encoding ascii
