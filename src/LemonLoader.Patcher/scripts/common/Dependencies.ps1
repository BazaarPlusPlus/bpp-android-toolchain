function Get-InteropDependency {
    param([string]$RepositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..')),
          [string]$SourceRoot)

    $root = [IO.Path]::GetFullPath((Join-Path $RepositoryRoot '../..'))
    $lock = Get-Content -LiteralPath (Join-Path $root 'eng/provenance.lock.json') -Raw | ConvertFrom-Json
    $interop = $lock.components | Where-Object name -CEQ 'Il2CppInterop'
    $revision = & git -C $root rev-parse HEAD
    [xml]$props = Get-Content -LiteralPath (Join-Path $RepositoryRoot 'Directory.Build.props') -Raw
    if ($interop.commit -cnotmatch '^[0-9a-f]{40}$' -or $revision -cnotmatch '^[0-9a-f]{40}$' -or
        $interop.commit -cne $props.Project.PropertyGroup.BundledIl2CppInteropRevision) {
        throw 'Patcher commit or generator revision does not match eng/provenance.lock.json.'
    }

    if (!$SourceRoot) { $SourceRoot = Join-Path $root $interop.path }
    $SourceRoot = [IO.Path]::GetFullPath($SourceRoot)
    # HEAD is the monorepo commit. Check the imported subtree before stamping its upstream revision.
    $tree = & git -C $SourceRoot rev-parse HEAD:./
    if ($LASTEXITCODE -ne 0 -or $tree -cne $interop.importedTree) {
        throw "Il2CppInterop source at '$SourceRoot' does not match the locked tree."
    }
    $changes = @(& git -C $SourceRoot status --porcelain -- .)
    if ($LASTEXITCODE -ne 0 -or $changes.Count) {
        throw "Il2CppInterop source at '$SourceRoot' has local changes."
    }
    return @{
        SourceRoot = $SourceRoot
        Revision = $interop.commit
        PatcherRevision = $revision
    }
}
