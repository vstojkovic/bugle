param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateSet('prepare', 'publish')]
    [string]$Action,

    [Parameter(Mandatory, Position = 1)]
    [string]$Version
)

$ErrorActionPreference = 'Stop'
$versionPattern = '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(\.(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*)?$'
if ($Version -cnotmatch $versionPattern) {
    throw 'Use a semantic version such as 1.5.1-rc.2 or 1.5.1, without a leading v or build metadata.'
}

$manifestPath = Join-Path $PSScriptRoot 'bugle\Cargo.toml'
$lockPath = Join-Path $PSScriptRoot 'Cargo.lock'
$manifest = [System.IO.File]::ReadAllText($manifestPath)
$lock = [System.IO.File]::ReadAllText($lockPath)
$packagePattern = '(?ms)^\[package\][ \t]*\r?\n.*?(?=^\[|\z)'
$packageMatches = [regex]::Matches($manifest, $packagePattern)
if ($packageMatches.Count -ne 1) {
    throw 'Expected exactly one package section in bugle\Cargo.toml.'
}
$package = $packageMatches[0]
$versionMatches = [regex]::Matches($package.Value, '(?m)^version[ \t]*=[ \t]*"(?<version>[^"]+)"[ \t]*\r?$')
$lockMatches = [regex]::Matches($lock, '(?m)^name = "bugle"\r?\nversion = "(?<version>[^"]+)"\r?$')
if ($versionMatches.Count -ne 1 -or $lockMatches.Count -ne 1) {
    throw 'Expected exactly one BUGLE version in the manifest and lockfile.'
}
$manifestVersion = $versionMatches[0].Groups['version']
$lockVersion = $lockMatches[0].Groups['version']
if ($manifestVersion.Value -cne $lockVersion.Value) {
    throw 'The BUGLE versions in the manifest and lockfile do not match.'
}

$status = & git -C $PSScriptRoot status --porcelain --untracked-files=normal
if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect the Git working tree.' }
if ($status) { throw 'Commit or stash all changes before running the release script.' }
$branch = & git -C $PSScriptRoot branch --show-current
if ($LASTEXITCODE -ne 0 -or -not $branch) { throw 'Unable to determine the current branch.' }

if ($Action -eq 'prepare') {
    if ($branch -eq 'master') { throw 'Create a release branch before preparing a version.' }
    if ($manifestVersion.Value -ceq $Version) { throw "Version $Version is already prepared." }

    $manifestIndex = $package.Index + $manifestVersion.Index
    $updatedManifest = $manifest.Remove($manifestIndex, $manifestVersion.Length).Insert($manifestIndex, $Version)
    $updatedLock = $lock.Remove($lockVersion.Index, $lockVersion.Length).Insert($lockVersion.Index, $Version)
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    try {
        [System.IO.File]::WriteAllText($manifestPath, $updatedManifest, $utf8)
        [System.IO.File]::WriteAllText($lockPath, $updatedLock, $utf8)
    }
    catch {
        [System.IO.File]::WriteAllText($manifestPath, $manifest, $utf8)
        [System.IO.File]::WriteAllText($lockPath, $lock, $utf8)
        throw
    }

    Write-Output "Prepared version $Version. Review, commit, and merge these changes into master."
    return
}

if ($branch -ne 'master') { throw 'Publish from master after the release PR has been merged.' }
if ($manifestVersion.Value -cne $Version) { throw "The committed package version is not $Version." }

$fetchUrl = @(& git -C $PSScriptRoot remote get-url origin)
if ($LASTEXITCODE -ne 0) { throw 'Unable to determine the origin fetch URL.' }
$pushUrl = @(& git -C $PSScriptRoot remote get-url --push --all origin)
if ($LASTEXITCODE -ne 0 -or $fetchUrl.Count -ne 1 -or $pushUrl.Count -ne 1 -or $fetchUrl[0] -cne $pushUrl[0]) {
    throw 'Origin must have one matching fetch and push URL.'
}
$head = & git -C $PSScriptRoot rev-parse HEAD
if ($LASTEXITCODE -ne 0) { throw 'Unable to determine the current commit.' }

function Assert-PublishTarget {
    $currentStatus = & git -C $PSScriptRoot status --porcelain --untracked-files=normal
    if ($LASTEXITCODE -ne 0 -or $currentStatus) { throw 'The working tree must remain clean.' }
    if ([System.IO.File]::ReadAllText($manifestPath) -cne $manifest -or
        [System.IO.File]::ReadAllText($lockPath) -cne $lock) {
        throw 'The version files changed during the release.'
    }
    $currentBranch = & git -C $PSScriptRoot branch --show-current
    if ($LASTEXITCODE -ne 0 -or $currentBranch -cne 'master') { throw 'The current branch must remain master.' }
    $currentHead = & git -C $PSScriptRoot rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $currentHead -cne $head) { throw 'The current commit changed during the release.' }
    $currentFetchUrl = @(& git -C $PSScriptRoot remote get-url origin)
    if ($LASTEXITCODE -ne 0) { throw 'Unable to determine the origin fetch URL.' }
    $currentPushUrl = @(& git -C $PSScriptRoot remote get-url --push --all origin)
    if ($LASTEXITCODE -ne 0 -or $currentFetchUrl.Count -ne 1 -or $currentPushUrl.Count -ne 1 -or
        $currentFetchUrl[0] -cne $fetchUrl[0] -or $currentPushUrl[0] -cne $pushUrl[0]) {
        throw 'The origin remote changed during the release.'
    }
    $remoteMaster = @(& git -C $PSScriptRoot ls-remote --exit-code origin refs/heads/master)
    if ($LASTEXITCODE -ne 0 -or $remoteMaster.Count -ne 1) { throw 'Unable to read origin/master.' }
    if (($remoteMaster[0] -split "`t")[0] -cne $head) {
        throw 'The current commit must match origin/master. Fetch and update master first.'
    }
}

Assert-PublishTarget
$tag = "v$Version"
& git -C $PSScriptRoot show-ref --verify --quiet "refs/tags/$tag"
if ($LASTEXITCODE -eq 0) { throw "Local tag $tag already exists; it will not be moved." }
if ($LASTEXITCODE -ne 1) { throw 'Unable to check local tags.' }
& git -C $PSScriptRoot ls-remote --exit-code --tags origin "refs/tags/$tag" | Out-Null
if ($LASTEXITCODE -eq 0) { throw "Remote tag $tag already exists; it will not be moved." }
if ($LASTEXITCODE -ne 2) { throw 'Unable to check remote tags.' }

Push-Location $PSScriptRoot
try {
    & (Join-Path $PSScriptRoot 'build-dev.ps1')
    & cargo test --locked --workspace --target x86_64-pc-windows-msvc
    if ($LASTEXITCODE -ne 0) { throw "Tests failed with exit code $LASTEXITCODE." }
}
finally {
    Pop-Location
}

Write-Output "Ready to tag commit $head as $tag on origin."
Write-Output 'Ensure the release has been reviewed and the game has been tested on a suitable machine.'
if ((Read-Host "Type $tag to create and push the tag") -cne $tag) {
    throw 'Release cancelled; no tag was created.'
}

Assert-PublishTarget
& git -C $PSScriptRoot tag -a $tag -m "Release $Version" $head
if ($LASTEXITCODE -ne 0) { throw "Could not create tag $tag." }
& git -C $PSScriptRoot push origin "refs/tags/$tag"
if ($LASTEXITCODE -ne 0) { throw "Push failed. Local tag $tag remains; inspect it before retrying." }
Write-Output "Pushed $tag. Check GitHub Actions and verify the release archive and game compatibility."
