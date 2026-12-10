$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

if ($env:OS -ne 'Windows_NT' -or
    [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
    throw 'Este script requiere Windows x64.'
}

# Consume el paquete local recién generado; no descarga assets de una Release.
$archive = 'build/windows/sameeri-windows-x86_64.zip'
$checksum = "$archive.sha256"
$installerInput = 'build/windows/installer-input'
foreach ($file in @($archive, $checksum, 'pubspec.yaml', 'inno_setup.iss')) {
    if (!(Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "Falta un archivo necesario: $file. Ejecuta primero scripts/build-windows.ps1."
    }
}

$pubspec = Get-Content -LiteralPath 'pubspec.yaml' -Raw
$versions = [regex]::Matches(
    $pubspec,
    '(?m)^version:[ \t]*(?<version>[0-9]+\.[0-9]+\.[0-9]+)(?:\+[0-9]+)?[ \t]*\r?$'
)
if ($versions.Count -ne 1) {
    throw 'pubspec.yaml debe contener una versión estable X.Y.Z, con build numérico opcional.'
}
$appVersion = $versions[0].Groups['version'].Value

$checksumEntry = [regex]::Match(
    (Get-Content -LiteralPath $checksum -Raw).Trim(),
    '^(?<hash>[0-9a-fA-F]{64})[ \t]+\*?(?<name>[^\r\n]+)$'
)
if (!$checksumEntry.Success -or
    $checksumEntry.Groups['name'].Value -ne (Split-Path $archive -Leaf)) {
    throw 'El archivo SHA-256 no identifica el ZIP de Windows esperado.'
}
$expectedHash = $checksumEntry.Groups['hash'].Value
$actualHash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash
if ($actualHash -ne $expectedHash) {
    throw 'El SHA-256 del ZIP de Windows es incorrecto.'
}

$installerToolRoot = ${env:ProgramFiles(x86)}
if ([string]::IsNullOrWhiteSpace($installerToolRoot)) {
    throw 'No se encontró la carpeta de programas de Windows para Inno Setup 6.'
}
$compiler = Join-Path $installerToolRoot 'Inno Setup 6/ISCC.exe'
if (!(Test-Path -LiteralPath $compiler -PathType Leaf)) {
    throw 'No se encontró Inno Setup 6 (ISCC.exe).'
}

# Esta carpeta contiene solo staging de compilación, nunca el perfil del usuario.
# Limpiarla impide arrastrar DLL o assets de un paquete anterior.
if (Test-Path -LiteralPath $installerInput) {
    Remove-Item -LiteralPath $installerInput -Recurse -Force
}
Expand-Archive -LiteralPath $archive -DestinationPath $installerInput
$executable = Join-Path $installerInput 'sameeri.exe'
if (!(Test-Path -LiteralPath $executable -PathType Leaf)) {
    throw 'El ZIP no contiene sameeri.exe en su raíz.'
}
$exe = Get-Item -LiteralPath $executable
$binaryVersion = [string]$exe.VersionInfo.ProductVersion
if ($binaryVersion.Split('+')[0] -ne $appVersion) {
    throw "La versión del ejecutable ($binaryVersion) no corresponde a pubspec.yaml ($appVersion)."
}

# Mismo bootstrap y comprobación de firma que windows-installer.yml.
$bootstrap = 'build/windows/MicrosoftEdgeWebview2Setup.exe'
Invoke-WebRequest -Uri 'https://go.microsoft.com/fwlink/p/?LinkId=2124703' -OutFile $bootstrap
$signature = Get-AuthenticodeSignature -LiteralPath $bootstrap
if ($signature.Status -ne 'Valid' -or
    $null -eq $signature.SignerCertificate -or
    $signature.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') {
    throw 'La firma del instalador de WebView2 no es válida.'
}

$installer = "build/windows/sameeri-$appVersion-windows-x64-autosetup.exe"
foreach ($previous in @($installer, "$installer.sha256")) {
    if (Test-Path -LiteralPath $previous) {
        Remove-Item -LiteralPath $previous -Force
    }
}
& $compiler "/DMyAppVersion=$appVersion" inno_setup.iss
if ($LASTEXITCODE -ne 0) {
    throw "Inno Setup terminó con código $LASTEXITCODE."
}
if (!(Test-Path -LiteralPath $installer -PathType Leaf)) {
    throw 'Inno Setup no generó el instalador esperado.'
}
$installerFile = Get-Item -LiteralPath $installer
if ($installerFile.Length -le 0) {
    throw 'El instalador generado está vacío.'
}
$digest = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
"$digest  $($installerFile.Name)" | Set-Content -LiteralPath "$installer.sha256" -Encoding ascii
Write-Host "Instalador preparado desde el ZIP local: $installer"
Write-Host "SHA-256: $digest"
