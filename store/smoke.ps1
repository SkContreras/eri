# Intended for a fresh Windows runner. Never delete or reset an existing profile.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$folder = Join-Path $env:RUNNER_TEMP 'Sameeri Store portable'
$zip = Join-Path $PSScriptRoot '../build/microsoft-store/artifacts/sameeri-store-windows-x64.zip'
Expand-Archive -LiteralPath $zip -DestinationPath $folder
$app = Join-Path $folder 'sameeri_store.exe'
$profiles = Join-Path $env:APPDATA 'SkContreras'
$community = Join-Path $profiles 'Sameeri/jiruhub'
if (Test-Path $community) { throw 'La prueba requiere un perfil nuevo.' }

foreach ($attempt in 1..2) {
    $process = Start-Process -FilePath $app -WorkingDirectory $folder -PassThru
    try {
        $deadline = [DateTime]::UtcNow.AddSeconds(45)
        do {
            if ($process.HasExited) { throw "Salida prematura con código $($process.ExitCode)" }
            $process.Refresh()
            $lock = Get-ChildItem $profiles -Filter 'sameeri-store.lock' -Recurse -File -ErrorAction SilentlyContinue
            $ready = ($null -ne $lock) -and ($process.MainWindowHandle -ne 0)
            if (!$ready) { Start-Sleep -Milliseconds 300 }
        } until ($ready -or [DateTime]::UtcNow -gt $deadline)
        if (!$ready) { throw 'No se creó la ventana o el perfil de Store.' }
        Start-Sleep -Seconds 2
        if (Test-Path $community) { throw 'La compilación abrió el perfil comunitario.' }
        if (!$process.CloseMainWindow() -or !$process.WaitForExit(20000) -or $process.ExitCode -ne 0) {
            throw 'No se pudo cerrar la ventana correctamente.'
        }
        Write-Host "Inicio y cierre $attempt correctos"
    } finally {
        if (!$process.HasExited) { Stop-Process -Id $process.Id }
        $process.Dispose()
    }
}
