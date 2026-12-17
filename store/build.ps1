# Verify the actual Windows installer ZIP with a temporary Store identity.
# Without an archive use the most recent verified build of the main commit.
param([string] $Archive)
$ErrorActionPreference = 'Stop'
$parameters = @('--validate-only')
if ($Archive) { $parameters += @('--archive', $Archive) }
python (Join-Path $PSScriptRoot 'local_msix.py') @parameters
if ($LASTEXITCODE -ne 0) { throw 'No se pudo validar el paquete de escritorio.' }
