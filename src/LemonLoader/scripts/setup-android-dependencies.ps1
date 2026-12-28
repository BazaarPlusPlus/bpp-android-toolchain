[CmdletBinding()]
param([switch]$JavaInteropOnly)

$ErrorActionPreference = "Stop"
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))
. (Join-Path $PSScriptRoot "common\AndroidDependencies.ps1")

# Sources are vendored in the monorepo; this only verifies them against its lockfile.
$names = if ($JavaInteropOnly) { @('Java.Interop') } else {
    @('Dobby', 'Il2CppInterop', 'HarmonyX', 'MonoMod', 'MonoMod.Common', 'Java.Interop')
}
foreach ($name in $names) {
    $source = Assert-AndroidDependencySource -Name $name -RepositoryRoot $repositoryRoot
    Write-Host "$name @ $($source.Revision.Substring(0, 12)) (tree $($source.Tree.Substring(0, 12))): $($source.Path)"
}
