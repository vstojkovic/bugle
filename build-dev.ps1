$ErrorActionPreference = 'Stop'

$target = 'x86_64-pc-windows-msvc'
$targetDir = Join-Path $PSScriptRoot 'target'
$outputDir = Join-Path $targetDir "$target\debug"
$steamDll = Join-Path $PSScriptRoot 'bugle\redist\steam_api64.dll'

& (Join-Path $PSScriptRoot 'verify-steam-dll.ps1')
& cargo build --locked --package bugle --target $target --target-dir $targetDir --manifest-path (Join-Path $PSScriptRoot 'Cargo.toml')
if ($LASTEXITCODE -ne 0) {
    throw "Cargo build failed with exit code $LASTEXITCODE."
}

Copy-Item -LiteralPath $steamDll -Destination (Join-Path $outputDir 'steam_api64.dll') -Force
Write-Host "Development build ready: $(Join-Path $outputDir 'bugle.exe')"
