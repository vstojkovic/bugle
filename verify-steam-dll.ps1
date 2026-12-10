$ErrorActionPreference = 'Stop'

$steamDll = Join-Path $PSScriptRoot 'bugle\redist\steam_api64.dll'
if (Test-Path Env:\STEAM_SDK_LOCATION) {
    if ([string]::IsNullOrWhiteSpace($env:STEAM_SDK_LOCATION)) {
        throw 'STEAM_SDK_LOCATION is empty.'
    }
    $sdkPath = $env:STEAM_SDK_LOCATION
}
else {
    $metadata = & cargo metadata --locked --format-version 1 --filter-platform x86_64-pc-windows-msvc --manifest-path (Join-Path $PSScriptRoot 'Cargo.toml')
    if ($LASTEXITCODE -ne 0) {
        throw "Cargo metadata failed with exit code $LASTEXITCODE."
    }
    $packages = @((($metadata | ConvertFrom-Json).packages) | Where-Object { $_.name -eq 'steamworks-sys' })
    if ($packages.Count -ne 1) {
        throw "Expected one steamworks-sys package, found $($packages.Count)."
    }
    $sdkPath = Join-Path (Split-Path -Parent $packages[0].manifest_path) 'lib\steam'
}

$sdkDll = Join-Path $sdkPath 'redistributable_bin\win64\steam_api64.dll'
if ((Get-FileHash -LiteralPath $steamDll -Algorithm SHA256).Hash -ne
    (Get-FileHash -LiteralPath $sdkDll -Algorithm SHA256).Hash) {
    throw "The bundled Steam DLL does not match the Steam SDK used by steamworks-sys. Update $steamDll from $sdkDll."
}
