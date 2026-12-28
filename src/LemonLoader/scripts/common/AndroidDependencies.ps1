function Get-AndroidDependencies {
    param(
        [string]$RepositoryRoot = [IO.Path]::GetFullPath(
            (Join-Path $PSScriptRoot "..\.."))
    )

    $manifestPath = Join-Path $RepositoryRoot "eng\AndroidDependencies.props"
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "Android dependency manifest was not found at '$manifestPath'."
    }

    [xml]$manifest = Get-Content -LiteralPath $manifestPath -Raw
    $properties = $manifest.Project.PropertyGroup
    foreach ($name in @(
        "AndroidNdkRevision",
        "AndroidCMakeRevision",
        "AndroidApiLevel",
        "AndroidIl2CppInteropVersion",
        "AndroidHarmonyXVersion",
        "AndroidMonoModVersion")) {
        if ([string]::IsNullOrWhiteSpace([string]$properties.$name)) {
            throw "Android dependency manifest property '$name' is missing."
        }
    }

    return $properties
}

# Sources are vendored beside this product. The monorepo lockfile owns their
# upstream commits and Git tree hashes; nothing here fetches or changes them.
function Get-LockedComponent {
    param(
        [Parameter(Mandatory)]
        [ValidateSet("LemonLoader", "Dobby", "Il2CppInterop", "HarmonyX", "MonoMod", "MonoMod.Common", "Java.Interop")]
        [string]$Name,

        [string]$RepositoryRoot = [IO.Path]::GetFullPath(
            (Join-Path $PSScriptRoot "..\.."))
    )

    $monorepoRoot = [IO.Path]::GetFullPath((Join-Path $RepositoryRoot '../..'))
    $lockPath = Join-Path $monorepoRoot 'eng/components.lock.json'
    if (!(Test-Path -LiteralPath $lockPath -PathType Leaf)) {
        throw "Component lockfile was not found at '$lockPath'; build from a complete monorepo checkout."
    }
    $lock = Get-Content -LiteralPath $lockPath -Raw | ConvertFrom-Json
    if ($lock.formatVersion -ne 1) { throw 'Unsupported component lockfile format.' }
    $component = @($lock.components | Where-Object name -CEQ $Name)
    if ($component.Count -ne 1) { throw "Component lockfile must contain exactly one '$Name' entry." }
    $component = $component[0]
    foreach ($field in @('commit', 'originalTree', 'importedTree')) {
        if ($component.$field -cnotmatch '^[0-9a-f]{40}$') { throw "Component '$Name' has an invalid $field." }
    }
    return [pscustomobject]@{
        Name = $Name
        Path = [IO.Path]::GetFullPath((Join-Path $monorepoRoot $component.path))
        Revision = [string]$component.commit
        OriginalTree = [string]$component.originalTree
        ImportedTree = [string]$component.importedTree
    }
}

function Get-AndroidDependencySourceRoot {
    param(
        [Parameter(Mandatory)][string]$Name,
        [string]$RepositoryRoot = [IO.Path]::GetFullPath(
            (Join-Path $PSScriptRoot "..\..")),
        [string]$SourceRoot
    )

    if ($SourceRoot) { return [IO.Path]::GetFullPath($SourceRoot) }
    return (Get-LockedComponent -Name $Name -RepositoryRoot $RepositoryRoot).Path
}

# Verify the vendored source, or an explicit checkout of the same source, and
# return its identity. A pruned component matches its imported tree here and its
# original tree in an upstream checkout.
function Assert-AndroidDependencySource {
    param(
        [Parameter(Mandatory)][string]$Name,
        [string]$RepositoryRoot = [IO.Path]::GetFullPath(
            (Join-Path $PSScriptRoot "..\..")),
        [string]$SourceRoot,
        [switch]$AllowDirty
    )

    $component = Get-LockedComponent -Name $Name -RepositoryRoot $RepositoryRoot
    $path = Get-AndroidDependencySourceRoot -Name $Name -RepositoryRoot $RepositoryRoot -SourceRoot $SourceRoot
    if (!(Test-Path -LiteralPath $path -PathType Container)) { throw "$Name source was not found at '$path'." }
    # HEAD:./ is the committed tree of this directory, at any depth of a checkout.
    $tree = @(& git -c core.longpaths=true -C $path rev-parse --verify --quiet 'HEAD:./')
    if ($LASTEXITCODE -ne 0 -or $tree.Count -ne 1) { throw "$Name source is not committed in a Git checkout: '$path'." }
    $tree = $tree[0].Trim()
    $changes = @(& git -c core.longpaths=true -C $path status --porcelain -- .)
    if ($LASTEXITCODE -ne 0) { throw "Could not inspect the $Name source state at '$path'." }
    $locked = $tree -cin @($component.ImportedTree, $component.OriginalTree)
    if (!$AllowDirty) {
        if (!$locked) {
            throw ("$Name source tree '$tree' does not match pinned tree '$($component.ImportedTree)'; " +
                'update eng/components.lock.json with the source change, or use a development build.')
        }
        if ($changes.Count) { throw "$Name source '$path' has local changes:`n$($changes -join "`n")" }
    }
    $revision = $component.Revision
    if (!$locked) {
        # Committed changes no longer are the upstream commit; stamp the checkout instead.
        $revision = (& git -c core.longpaths=true -C $path rev-parse HEAD).Trim()
        if ($LASTEXITCODE -ne 0) { throw "Could not read the $Name checkout revision." }
    }
    return [pscustomobject]@{
        Name = $Name
        Path = $path
        Revision = $revision
        Tree = $tree
        Changes = $changes
        Dirty = !$locked -or $changes.Count -ne 0
    }
}

# The helpers below select and prepare the separately archived runtime source.
# Several revisions can identify the same source; the first one is checked out.
function Get-PinnedSourceRoot {
    param([Parameter(Mandatory)][string]$Name,
          [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string[]]$Revision,
          [Parameter(Mandatory)][string]$RepositoryRoot, [string]$SourceRoot)
    if ($SourceRoot) { return [IO.Path]::GetFullPath($SourceRoot) }
    $sibling = [IO.Path]::GetFullPath((Join-Path $RepositoryRoot "../$Name"))
    if (Test-Path -LiteralPath (Join-Path $sibling '.git')) {
        $head = @(& git -c core.longpaths=true -C $sibling rev-parse HEAD 2>$null)
        if ($LASTEXITCODE -eq 0 -and $head.Count -eq 1 -and $head[0].Trim() -cin $Revision) {
            return $sibling
        }
    }
    return [IO.Path]::GetFullPath((Join-Path $RepositoryRoot ".dependencies/$Name/$($Revision[0])"))
}

function Assert-AndroidSourceCheckout {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string[]]$Revision,
          [switch]$AllowUntracked)
    if (!(Test-Path -LiteralPath (Join-Path $Path '.git'))) { throw "Source is not a Git checkout: '$Path'." }
    $head = @(& git -c core.longpaths=true -C $Path rev-parse HEAD)
    if ($LASTEXITCODE -ne 0 -or $head.Count -ne 1 -or $head[0].Trim() -cnotin $Revision) {
        throw "Source '$Path' does not match pinned revision '$($Revision -join "' or '")'; use a separate checkout."
    }
    $statusArguments = @('status', '--porcelain')
    if ($AllowUntracked) { $statusArguments += '--untracked-files=no' }
    $changes = @(& git -c core.longpaths=true -C $Path @statusArguments)
    if ($LASTEXITCODE -ne 0 -or $changes.Count) { throw "Source '$Path' has local changes; setup will not modify it." }
}

function Initialize-AndroidSourceCheckout {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Url,
          [Parameter(Mandatory)][string[]]$Revision, [switch]$AllowUntracked)
    if (Test-Path -LiteralPath $Path) {
        Assert-AndroidSourceCheckout -Path $Path -Revision $Revision -AllowUntracked:$AllowUntracked
        return
    }
    $commit = $Revision[0]
    $Path = [IO.Path]::GetFullPath($Path)
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    $stagingPrefix = Join-Path ([IO.Path]::GetDirectoryName($Path)) '.staging-'
    $staging = "$stagingPrefix$([Guid]::NewGuid().ToString('N'))"
    try {
        $cloneArguments = @('--config', 'core.longpaths=true', '--no-checkout')
        if ($Url.StartsWith('https://', [StringComparison]::OrdinalIgnoreCase)) {
            $cloneArguments += '--filter=blob:none'
        }
        & git -c core.longpaths=true clone @cloneArguments $Url $staging
        if ($LASTEXITCODE -ne 0) { throw "Could not clone source '$Url'." }
        & git -c core.longpaths=true -C $staging cat-file -e "$commit^{commit}" 2>$null
        if ($LASTEXITCODE -ne 0) {
            & git -c core.longpaths=true -C $staging fetch --no-tags origin $commit
            if ($LASTEXITCODE -ne 0) { throw "Pinned revision '$commit' is unavailable from '$Url'." }
        }
        & git -c core.longpaths=true -C $staging checkout --detach $commit
        if ($LASTEXITCODE -ne 0) { throw "Could not check out pinned revision '$commit'." }
        Assert-AndroidSourceCheckout -Path $staging -Revision $commit
        [IO.Directory]::Move($staging, $Path)
    }
    finally {
        if (Test-Path -LiteralPath $staging) {
            $expected = [IO.Path]::GetFullPath($stagingPrefix)
            if (![IO.Path]::GetFullPath($staging).StartsWith($expected, [StringComparison]::Ordinal)) {
                throw "Refusing to clean an unexpected source staging path."
            }
            Remove-Item -LiteralPath $staging -Recurse -Force
        }
    }
}
