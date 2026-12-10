Describe 'Release script' {
    BeforeAll {
        $script:originalPath = $env:PATH
        $script:originalGitConfig = $env:GIT_CONFIG_GLOBAL
        $script:originalGitSystem = $env:GIT_CONFIG_NOSYSTEM
        $script:originalGitPrompt = $env:GIT_TERMINAL_PROMPT
        $script:releaseSource = Join-Path (Split-Path $PSScriptRoot) 'release.ps1'
        $env:GIT_CONFIG_GLOBAL = Join-Path $TestDrive 'gitconfig'
        $env:GIT_CONFIG_NOSYSTEM = '1'
        $env:GIT_TERMINAL_PROMPT = '0'
        Set-Content -LiteralPath $env:GIT_CONFIG_GLOBAL -Value ''
    }

    BeforeEach {
        $script:repo = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $script:remote = "$repo.git"
        $tools = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        New-Item -ItemType Directory -Path $repo, $tools, (Join-Path $repo 'bugle') | Out-Null
        Copy-Item -LiteralPath $releaseSource -Destination $repo
        Set-Content -LiteralPath (Join-Path $repo 'bugle\Cargo.toml') -Value "[package]`nname = `"bugle`"`nversion = `"1.0.0`"`n`n[dependencies]`n"
        Set-Content -LiteralPath (Join-Path $repo 'Cargo.lock') -Value "[[package]]`nname = `"bugle`"`nversion = `"1.0.0`"`n"
        Set-Content -LiteralPath (Join-Path $repo 'build-dev.ps1') -Value 'Write-Host "Test build"'
        Set-Content -LiteralPath (Join-Path $tools 'cargo.cmd') -Value "@echo off`r`nexit /b %BUGLE_TEST_CARGO_EXIT%"
        $env:BUGLE_TEST_CARGO_EXIT = '0'
        $env:PATH = "$tools;$originalPath"

        & git init --quiet -b master $repo
        & git -C $repo config user.name 'Release Test'
        & git -C $repo config user.email 'release-test@example.invalid'
        & git -C $repo add .
        & git -C $repo commit --quiet -m initial
        & git init --quiet --bare $remote
        & git -C $repo remote add origin $remote
        & git -C $repo push --quiet origin master
        if ($LASTEXITCODE -ne 0) { throw 'Failed to initialize the test repository.' }
    }

    AfterAll {
        $env:PATH = $originalPath
        $env:GIT_CONFIG_GLOBAL = $originalGitConfig
        $env:GIT_CONFIG_NOSYSTEM = $originalGitSystem
        $env:GIT_TERMINAL_PROMPT = $originalGitPrompt
        Remove-Item Env:\BUGLE_TEST_CARGO_EXIT -ErrorAction SilentlyContinue
    }

    Describe 'Release preparation' {
        It 'updates both versions on a release branch' {
            & git -C $repo switch --quiet -c release
            & (Join-Path $repo 'release.ps1') prepare '1.5.1-rc.2'
            Get-Content -Raw (Join-Path $repo 'bugle\Cargo.toml') | Should -Match 'version = "1\.5\.1-rc\.2"'
            Get-Content -Raw (Join-Path $repo 'Cargo.lock') | Should -Match 'version = "1\.5\.1-rc\.2"'
        }

        It 'rejects invalid versions without changing files' {
            & git -C $repo switch --quiet -c release
            { & (Join-Path $repo 'release.ps1') prepare '1.5.1-rc.01' } | Should -Throw
            Get-Content -Raw (Join-Path $repo 'bugle\Cargo.toml') | Should -Match 'version = "1\.0\.0"'
        }

        It 'refuses a dirty worktree' {
            & git -C $repo switch --quiet -c release
            Set-Content -LiteralPath (Join-Path $repo 'uncommitted.txt') -Value 'change'
            { & (Join-Path $repo 'release.ps1') prepare '1.5.1-rc.2' } | Should -Throw
            Get-Content -Raw (Join-Path $repo 'Cargo.lock') | Should -Match 'version = "1\.0\.0"'
        }
    }

    Describe 'Release publishing' {
        It 'refuses to publish a commit that differs from origin master' {
            Set-Content -LiteralPath (Join-Path $repo 'new.txt') -Value 'new'
            & git -C $repo add new.txt
            & git -C $repo commit --quiet -m 'unpublished'
            { & (Join-Path $repo 'release.ps1') publish '1.0.0' } | Should -Throw
            (& git -C $repo tag --list) | Should -BeNullOrEmpty
        }

        It 'does not tag or push when confirmation is declined' {
            Mock Read-Host { 'no' }
            { & (Join-Path $repo 'release.ps1') publish '1.0.0' } | Should -Throw
            (& git -C $repo tag --list) | Should -BeNullOrEmpty
            (& git --git-dir $remote tag --list) | Should -BeNullOrEmpty
        }

        It 'does not tag or push when tests fail' {
            $env:BUGLE_TEST_CARGO_EXIT = '1'
            { & (Join-Path $repo 'release.ps1') publish '1.0.0' } | Should -Throw
            (& git -C $repo tag --list) | Should -BeNullOrEmpty
            (& git --git-dir $remote tag --list) | Should -BeNullOrEmpty
        }

        It 'refuses to reuse an existing tag' {
            & git -C $repo tag -a v1.0.0 -m existing
            { & (Join-Path $repo 'release.ps1') publish '1.0.0' } | Should -Throw
            (& git --git-dir $remote tag --list) | Should -BeNullOrEmpty
        }

        It 'rechecks the worktree after confirmation' {
            Mock Read-Host {
                Set-Content -LiteralPath (Join-Path $repo 'new.txt') -Value 'change'
                'v1.0.0'
            }
            { & (Join-Path $repo 'release.ps1') publish '1.0.0' } | Should -Throw
            (& git -C $repo tag --list) | Should -BeNullOrEmpty
            (& git --git-dir $remote tag --list) | Should -BeNullOrEmpty
        }

        It 'pushes an annotated tag after confirmation' {
            Mock Read-Host { 'v1.0.0' }
            & (Join-Path $repo 'release.ps1') publish '1.0.0'
            (& git --git-dir $remote cat-file -t refs/tags/v1.0.0) | Should -Be 'tag'
        }
    }
}
