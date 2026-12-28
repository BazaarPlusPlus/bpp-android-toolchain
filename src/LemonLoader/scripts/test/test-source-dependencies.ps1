$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
. (Join-Path $repositoryRoot 'scripts/common/AndroidDependencies.ps1')
. (Join-Path $repositoryRoot 'scripts/common/RuntimeProfiles.ps1')
$fixture = Join-Path $repositoryRoot "Output/Tests/SourceDependencies/$([Guid]::NewGuid().ToString('N'))"
. (Join-Path $PSScriptRoot '../common/TestFixtures.ps1')
try {
    [void][IO.Directory]::CreateDirectory($fixture)
    function Assert-Equal($Expected, $Actual) {
        if ($Expected -cne $Actual) { throw "Expected '$Expected', got '$Actual'." }
    }
    function Assert-Rejected([scriptblock]$Action, [string]$Message) {
        try { & $Action } catch {
            if ($Message -and !$_.Exception.Message.Contains($Message)) { throw }
            return
        }
        throw 'Expected source verification to reject the input.'
    }
    function Invoke-FixtureGit([string]$Path, [string[]]$Arguments) {
        & git -c core.longpaths=true -C $Path @Arguments | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Fixture git failed: $Arguments" }
    }
    function Write-Fixture([string]$Path, [string]$Content) {
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
        [IO.File]::WriteAllText($Path, $Content)
    }
    function Commit-Fixture([string]$Path, [string[]]$Options = @()) {
        Invoke-FixtureGit $Path @('add', '.')
        Invoke-FixtureGit $Path (@('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '--quiet', '-m', 'fixture') + $Options)
        return (& git -C $Path rev-parse HEAD).Trim()
    }

    # The lockfile describes this checkout's vendored components.
    foreach ($name in @('Dobby', 'Il2CppInterop', 'HarmonyX', 'MonoMod', 'MonoMod.Common', 'Java.Interop')) {
        $component = Get-LockedComponent -Name $name
        Assert-Equal $component.Path (Get-AndroidDependencySourceRoot -Name $name)
        Assert-Equal ([IO.Path]::GetFullPath((Join-Path $repositoryRoot "../$(if ($name -ceq 'MonoMod.Common') { 'MonoMod/' })$name"))) $component.Path
    }
    [void](Get-LockedComponent -Name LemonLoader)

    # A monorepo with the product, one plain and one pruned component.
    $monorepo = Join-Path $fixture 'monorepo'
    $product = Join-Path $monorepo 'src/LemonLoader'
    Copy-Item -LiteralPath (Join-Path $repositoryRoot '.gitignore') -Destination (New-Item -ItemType Directory -Force -Path $product)
    $upstream = Join-Path $fixture 'upstream'
    Write-Fixture (Join-Path $upstream 'code.txt') 'upstream'
    Write-Fixture (Join-Path $upstream 'pruned.bin') 'desktop only'
    Invoke-FixtureGit $upstream @('init', '--quiet')
    $upstreamCommit = Commit-Fixture $upstream
    $originalTree = (& git -C $upstream rev-parse 'HEAD^{tree}').Trim()
    $dobby = Join-Path $monorepo 'src/Dobby'
    $monoMod = Join-Path $monorepo 'src/MonoMod'
    Write-Fixture (Join-Path $dobby 'code.txt') 'upstream'
    Write-Fixture (Join-Path $dobby 'pruned.bin') 'desktop only'
    Write-Fixture (Join-Path $dobby '.gitignore') "obj/`n"
    Write-Fixture (Join-Path $monoMod 'code.txt') 'upstream'
    Invoke-FixtureGit $monorepo @('init', '--quiet')
    [void](Commit-Fixture $monorepo)
    $dobbyTree = (& git -C $monorepo rev-parse 'HEAD:src/Dobby').Trim()
    $lock = [ordered]@{ formatVersion = 1; components = @(
        [ordered]@{ name = 'Dobby'; path = 'src/Dobby'; commit = 'a' * 40; originalTree = $dobbyTree; importedTree = $dobbyTree }
        [ordered]@{ name = 'MonoMod'; path = 'src/MonoMod'; commit = $upstreamCommit; originalTree = $originalTree
            importedTree = (& git -C $monorepo rev-parse 'HEAD:src/MonoMod').Trim() }
    ) }
    $lockPath = Join-Path $monorepo 'eng/components.lock.json'
    Write-Fixture $lockPath ($lock | ConvertTo-Json -Depth 5)
    [void](Commit-Fixture $monorepo)

    $source = Assert-AndroidDependencySource -Name Dobby -RepositoryRoot $product
    Assert-Equal ([IO.Path]::GetFullPath($dobby)) $source.Path
    Assert-Equal ('a' * 40) $source.Revision
    Assert-Equal $false $source.Dirty
    # Pruned component: imported tree here, original tree in an upstream checkout.
    Assert-Equal $upstreamCommit (Assert-AndroidDependencySource -Name MonoMod -RepositoryRoot $product).Revision
    Assert-Equal $originalTree (Assert-AndroidDependencySource -Name MonoMod -RepositoryRoot $product -SourceRoot $upstream).Tree
    Assert-Rejected { Assert-AndroidDependencySource -Name Dobby -RepositoryRoot $product -SourceRoot $upstream } 'does not match pinned tree'
    Assert-Rejected { Get-LockedComponent -Name HarmonyX -RepositoryRoot $product } 'exactly one'
    Assert-Rejected { Get-LockedComponent -Name Dobby -RepositoryRoot $upstream } 'lockfile was not found'

    # Ignored build output is not a source change; edits and new files are.
    Write-Fixture (Join-Path $dobby 'obj/output.txt') 'generated'
    [void](Assert-AndroidDependencySource -Name Dobby -RepositoryRoot $product)
    Write-Fixture (Join-Path $dobby 'added.txt') 'untracked'
    Assert-Rejected { Assert-AndroidDependencySource -Name Dobby -RepositoryRoot $product } 'local changes'
    [IO.File]::Delete((Join-Path $dobby 'added.txt'))
    Write-Fixture (Join-Path $dobby 'code.txt') 'local work'
    Assert-Rejected { Assert-AndroidDependencySource -Name Dobby -RepositoryRoot $product } 'local changes'
    Assert-Equal 'local work' ([IO.File]::ReadAllText((Join-Path $dobby 'code.txt')))
    Assert-Equal $true (Assert-AndroidDependencySource -Name Dobby -RepositoryRoot $product -AllowDirty).Dirty
    # Another component's changes do not affect this one.
    [void](Assert-AndroidDependencySource -Name MonoMod -RepositoryRoot $product)

    # A committed source change needs a matching lockfile update, also on a pull request branch.
    $changedCommit = Commit-Fixture $monorepo
    Assert-Rejected { Assert-AndroidDependencySource -Name Dobby -RepositoryRoot $product } 'update eng/components.lock.json'
    $development = Assert-AndroidDependencySource -Name Dobby -RepositoryRoot $product -AllowDirty
    Assert-Equal $true $development.Dirty
    Assert-Equal $changedCommit $development.Revision
    $lock.components[0].importedTree = (& git -C $monorepo rev-parse 'HEAD:src/Dobby').Trim()
    Write-Fixture $lockPath ($lock | ConvertTo-Json -Depth 5)
    Assert-Equal $false (Assert-AndroidDependencySource -Name Dobby -RepositoryRoot $product).Dirty
    Write-Host 'PASS vendored source verification: lockfile trees, pruned components, local, untracked and committed changes'

    # The runtime source is archived separately and keeps standalone checkouts.
    $origin = Join-Path $fixture 'origin'
    [void][IO.Directory]::CreateDirectory($origin)
    Invoke-FixtureGit $origin @('init', '--quiet')
    $first = Commit-Fixture $origin @('--allow-empty')
    $archive = Commit-Fixture $origin @('--allow-empty', '--amend', '-m', 'archive')
    $second = Commit-Fixture $origin @('--allow-empty', '-m', 'second')
    $runtimeConfig = Get-Content -LiteralPath (Join-Path $repositoryRoot 'eng/runtime-profiles.json') -Raw | ConvertFrom-Json
    $runtimeConfig.profiles.android.revision = $first
    $runtimeConfig.profiles.bionic.revision = $first
    $runtimeConfig.archiveRevision = $archive
    $runtimeConfig.repositoryUrl = 'https://invalid.example/never-fetch'
    Write-Fixture (Join-Path $product 'eng/runtime-profiles.json') ($runtimeConfig | ConvertTo-Json -Depth 5)
    $profile = Get-RuntimeProfile -RepositoryRoot $product -Name android
    $runtime = Join-Path $monorepo 'src/dotnet-runtime'
    $runtimeCache = [IO.Path]::GetFullPath((Join-Path $product ".dependencies/dotnet-runtime/$archive"))
    Assert-Equal $runtimeCache (Get-RuntimeSourceRoot -Profile $profile -RepositoryRoot $product)
    $fixtureScripts = Join-Path $product 'scripts'
    [void][IO.Directory]::CreateDirectory((Join-Path $fixtureScripts 'common'))
    Copy-Item -LiteralPath (Join-Path $repositoryRoot 'scripts/setup-runtime.ps1') -Destination $fixtureScripts
    foreach ($helper in @('AndroidDependencies.ps1', 'RuntimeProfiles.ps1')) {
        Copy-Item -LiteralPath (Join-Path $repositoryRoot "scripts/common/$helper") -Destination (Join-Path $fixtureScripts 'common')
    }
    # Setup checks out the archive commit; the original revision is accepted as equivalent.
    Initialize-AndroidSourceCheckout -Path $runtime -Url $origin -Revision $archive, $first
    foreach ($revision in @($archive, $first)) {
        Invoke-FixtureGit $runtime @('fetch', '--quiet', $origin, $revision)
        Invoke-FixtureGit $runtime @('checkout', '--quiet', '--detach', $revision)
        Assert-Equal ([IO.Path]::GetFullPath($runtime)) (Get-RuntimeSourceRoot -Profile $profile -RepositoryRoot $product)
        & (Join-Path $fixtureScripts 'setup-runtime.ps1')
        Assert-Equal $revision ((& git -C $runtime rev-parse HEAD).Trim())
    }
    Write-Fixture (Join-Path $runtime '.lemonloader-runtime-build.lock') 'retained'
    & (Join-Path $fixtureScripts 'setup-runtime.ps1')
    Assert-Equal 'retained' ([IO.File]::ReadAllText((Join-Path $runtime '.lemonloader-runtime-build.lock')))
    Invoke-FixtureGit $runtime @('checkout', '--quiet', '--detach', $second)
    Assert-Equal $runtimeCache (Get-RuntimeSourceRoot -Profile $profile -RepositoryRoot $product)
    Assert-Equal $runtime (Get-RuntimeSourceRoot -Profile $profile -RepositoryRoot $product -SourceRoot $runtime)
    Assert-Rejected { & (Join-Path $fixtureScripts 'setup-runtime.ps1') -SourceRoot $runtime } 'does not match pinned revision'
    Assert-Equal $second ((& git -C $runtime rev-parse HEAD).Trim())
    Initialize-AndroidSourceCheckout -Path $runtimeCache -Url $origin -Revision $archive
    & (Join-Path $fixtureScripts 'setup-runtime.ps1') -RuntimeProfile bionic
    $invalid = Join-Path $product '.dependencies/invalid'
    Assert-Rejected { Initialize-AndroidSourceCheckout -Path $invalid -Url $origin -Revision ('0' * 40) }
    if ((Test-Path -LiteralPath $invalid) -or @(Get-ChildItem -Path (Join-Path (Split-Path $invalid) '.staging-*') -ErrorAction SilentlyContinue).Count) {
        throw 'Failed setup published or left staging output.'
    }
    Assert-Rejected { & (Join-Path $fixtureScripts 'setup-runtime.ps1') -RuntimeProfile bionic -Pack } 'No published runtime pack'
    $runtimeConfig.repositoryUrl = 'http://invalid.example/insecure'
    Write-Fixture (Join-Path $product 'eng/runtime-profiles.json') ($runtimeConfig | ConvertTo-Json -Depth 5)
    Assert-Rejected { Get-RuntimeRepositoryUrl -RepositoryRoot $product } 'absolute HTTPS URL'
    $global:LASTEXITCODE = 0
    Write-Host 'PASS runtime source: archive and original revisions, conflicting siblings, isolated caches, explicit roots and non-mutating setup'
} finally {
    Remove-TestFixture -Path $fixture
}
