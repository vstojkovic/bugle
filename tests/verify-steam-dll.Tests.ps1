Describe 'Steam redistributable verification' {
    BeforeAll {
        $script:originalPath = $env:PATH
        $script:originalSdk = $env:STEAM_SDK_LOCATION
        $script:verifySource = Join-Path (Split-Path $PSScriptRoot) 'verify-steam-dll.ps1'
    }

    BeforeEach {
        $script:repo = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $script:sdk = Join-Path $repo 'sdk'
        $tools = Join-Path $repo 'tools'
        $redist = Join-Path $repo 'bugle\redist'
        $sdkRedist = Join-Path $sdk 'redistributable_bin\win64'
        New-Item -ItemType Directory -Path $redist, $sdkRedist, $tools -Force | Out-Null
        Copy-Item -LiteralPath $verifySource -Destination $repo
        Set-Content -LiteralPath (Join-Path $redist 'steam_api64.dll') -Value 'matching DLL'
        Set-Content -LiteralPath (Join-Path $sdkRedist 'steam_api64.dll') -Value 'matching DLL'
        $env:STEAM_SDK_LOCATION = $sdk
        $env:PATH = "$tools;$originalPath"
    }

    AfterAll {
        $env:PATH = $originalPath
        if ($null -eq $originalSdk) {
            Remove-Item Env:\STEAM_SDK_LOCATION -ErrorAction SilentlyContinue
        }
        else {
            $env:STEAM_SDK_LOCATION = $originalSdk
        }
        Remove-Item Env:\BUGLE_TEST_METADATA -ErrorAction SilentlyContinue
    }

    It 'accepts a DLL matching the configured SDK' {
        { & (Join-Path $repo 'verify-steam-dll.ps1') } | Should -Not -Throw
    }

    It 'rejects a DLL that does not match the configured SDK' {
        Set-Content -LiteralPath (Join-Path $sdk 'redistributable_bin\win64\steam_api64.dll') -Value 'different DLL'
        { & (Join-Path $repo 'verify-steam-dll.ps1') } | Should -Throw '*does not match*'
    }

    It 'rejects a missing SDK DLL' {
        Remove-Item -LiteralPath (Join-Path $sdk 'redistributable_bin\win64\steam_api64.dll')
        { & (Join-Path $repo 'verify-steam-dll.ps1') } | Should -Throw
    }

    It 'uses the SDK of the resolved steamworks-sys package by default' {
        Remove-Item Env:\STEAM_SDK_LOCATION
        $crate = Join-Path $repo 'crate'
        New-Item -ItemType Directory -Path (Join-Path $crate 'lib') -Force | Out-Null
        Move-Item -LiteralPath $sdk -Destination (Join-Path $crate 'lib\steam')
        $env:BUGLE_TEST_METADATA = @{ packages = @(@{ name = 'steamworks-sys'; manifest_path = (Join-Path $crate 'Cargo.toml') }) } | ConvertTo-Json -Compress
        Set-Content -LiteralPath (Join-Path $tools 'cargo.cmd') -Value "@echo off`r`necho %BUGLE_TEST_METADATA%`r`nexit /b 0"
        { & (Join-Path $repo 'verify-steam-dll.ps1') } | Should -Not -Throw
    }
}
