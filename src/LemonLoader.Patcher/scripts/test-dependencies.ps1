$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $PSScriptRoot 'common/Dependencies.ps1')
$fixture = Join-Path $repositoryRoot "Output/Tests/Dependencies/$([Guid]::NewGuid().ToString('N'))"
. (Join-Path $PSScriptRoot 'common/TestFixtures.ps1')
try {
    [void][IO.Directory]::CreateDirectory($fixture)
    function Assert-Equal($Expected, $Actual) {
        if ($Expected -cne $Actual) { throw "Expected '$Expected', got '$Actual'." }
    }
    function Assert-Rejected([scriptblock]$Action) {
        try { & $Action } catch { return }
        throw 'Expected source setup to reject the checkout.'
    }
    function Invoke-FixtureGit([string]$Path, [string[]]$Arguments) {
        & git -C $Path @Arguments | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Fixture git failed: $Arguments" }
    }
    $dependency = Get-InteropDependency
    Assert-Equal ([IO.Path]::GetFullPath((Join-Path $repositoryRoot '../Il2CppInterop'))) $dependency.SourceRoot

    $product = Join-Path $fixture 'src/LemonLoader.Patcher'
    $source = Join-Path $fixture 'src/Il2CppInterop'
    [void][IO.Directory]::CreateDirectory($product)
    [void][IO.Directory]::CreateDirectory($source)
    [void][IO.Directory]::CreateDirectory((Join-Path $fixture 'eng'))
    Copy-Item -LiteralPath (Join-Path $repositoryRoot 'Directory.Build.props') -Destination $product
    $file = Join-Path $source 'input.txt'
    [IO.File]::WriteAllText($file, 'original')
    Invoke-FixtureGit $fixture @('init', '--quiet')
    Invoke-FixtureGit $fixture @('add', 'src')
    Invoke-FixtureGit $fixture @('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '--quiet', '-m', 'fixture')
    $tree = (& git -C $fixture rev-parse HEAD:src/Il2CppInterop).Trim()
    $lock = Get-Content -LiteralPath (Join-Path $repositoryRoot '../../eng/components.lock.json') -Raw | ConvertFrom-Json
    $interop = $lock.components | Where-Object name -CEQ 'Il2CppInterop'
    $interop.importedTree = $tree
    $lockPath = Join-Path $fixture 'eng/components.lock.json'
    $lock | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $lockPath
    $resolved = Get-InteropDependency -RepositoryRoot $product
    Assert-Equal $source $resolved.SourceRoot
    Assert-Equal $interop.commit $resolved.Revision
    Assert-Equal ($lock.components | Where-Object name -CEQ 'LemonLoader.Patcher').commit $resolved.PatcherRevision
    Assert-Rejected { Get-InteropDependency -RepositoryRoot $product -SourceRoot $product }
    [IO.File]::WriteAllText($file, 'local work')
    Assert-Rejected { Get-InteropDependency -RepositoryRoot $product }
    Assert-Equal 'local work' ([IO.File]::ReadAllText($file))
    Write-Host 'PASS locked generator subtree, upstream revisions and non-mutating source checks'
} finally {
    Remove-TestFixture -Path $fixture
}
