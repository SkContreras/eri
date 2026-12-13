# Run with PowerShell 7 in the repository checkout.
# No signing keys, Partner Center login or production credentials are needed.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($env:OS -ne 'Windows_NT' -or
    [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
    throw 'Se requiere Windows x64.'
}

function Invoke-Checked {
    param([string] $Program, [string[]] $Arguments)
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Program terminó con código $LASTEXITCODE."
    }
}

Push-Location (Join-Path $PSScriptRoot '..')
try {
    Invoke-Checked python @('-m', 'unittest', 'discover', '-s', 'store', '-v')
    Invoke-Checked flutter @('--no-version-check', 'precache', '--windows')
    Invoke-Checked python @('store/prepare.py')
    Push-Location 'build/microsoft-store'
    try {
        Invoke-Checked flutter @('pub', 'get', '--enforce-lockfile')
        Invoke-Checked python @('../../store/prepare.py', '--windows-assets')
        Invoke-Checked flutter @('pub', 'get', '--offline', '--enforce-lockfile')
        Invoke-Checked dart @('analyze', 'lib', 'test', 'integration_test')
        Invoke-Checked flutter @('test', '--no-pub', '--reporter', 'expanded', 'test/library_test.dart', 'test/home_test.dart')
        $oldArtwork = $env:SAMEERI_STORE_ARTWORK
        try {
            $env:SAMEERI_STORE_ARTWORK = Join-Path $PWD 'logos'
            Invoke-Checked flutter @('test', '--no-pub', '--reporter', 'expanded', 'test/artwork_test.dart')
            Copy-Item 'logos/app_icon.ico' 'windows/runner/resources/app_icon.ico'
        } finally {
            $env:SAMEERI_STORE_ARTWORK = $oldArtwork
        }
        $oldPreviews = $env:SAMEERI_STORE_PREVIEWS
        try {
            $env:SAMEERI_STORE_PREVIEWS = Join-Path $PWD 'previews'
            Invoke-Checked flutter @('test', '--no-pub', '--reporter', 'expanded', 'test/preview_test.dart')
        } finally {
            $env:SAMEERI_STORE_PREVIEWS = $oldPreviews
        }
        Copy-Item 'logos/AppTile.png' 'previews/AppTile.png'
        $version = ((Select-String -Path pubspec.yaml -Pattern '^version: (.+)$').Matches[0].Groups[1]).Value
        $version = $version.Replace('+', '.')
        Invoke-Checked flutter @('build', 'windows', '--release', '--no-pub', "--dart-define=ERI_MSIX_VERSION=$version")
        $release = (Resolve-Path 'build/windows/x64/runner/Release').Path
        Get-ChildItem -LiteralPath $release -File -Recurse | Select-Object FullName, Length | Format-Table -AutoSize
        $oldPath = $env:PATH
        $oldLibrary = $env:SAMEERI_STORE_LIBMPV
        try {
            $env:SAMEERI_STORE_LIBMPV = (Resolve-Path "$release/libmpv-2.dll").Path
            $env:PATH = "$release;$oldPath"
            Invoke-Checked flutter @('test', '--no-pub', '--reporter', 'expanded', 'test/playback_test.dart')
        } finally {
            $env:PATH = $oldPath
            $env:SAMEERI_STORE_LIBMPV = $oldLibrary
        }
    } finally {
        Pop-Location
    }
    Invoke-Checked python @('store/package.py')
} finally {
    Pop-Location
}
