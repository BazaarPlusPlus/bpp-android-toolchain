#requires -Version 7.0
[CmdletBinding(DefaultParameterSetName = 'Source')]
param(
    [ValidateSet('android', 'bionic')][string]$RuntimeProfile = 'android',
    [Parameter(ParameterSetName = 'Source')][string]$SourceRoot,
    [Parameter(ParameterSetName = 'Pack', Mandatory)][switch]$Pack,
    [Parameter(ParameterSetName = 'Pack')][string]$PackRoot
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common/AndroidDependencies.ps1')
. (Join-Path $PSScriptRoot 'common/RuntimeProfiles.ps1')
$profile = Get-RuntimeProfile -Name $RuntimeProfile
if ($Pack) {
    # The default destination is where product builds look for the pack.
    if (!$PackRoot) { $PackRoot = Join-Path $PSScriptRoot "../Output/RuntimePacks/$($profile.revision)/$($profile.rid)" }
    Install-RuntimeProfilePack -Profile $profile -Destination $PackRoot
    Write-Host "Runtime pack: $([IO.Path]::GetFullPath($PackRoot))"
    return
}
$source = Get-RuntimeSourceRoot -Profile $profile -SourceRoot $SourceRoot
Initialize-AndroidSourceCheckout -Path $source -Url (Get-RuntimeRepositoryUrl) `
    -Revision $profile.archiveRevision, $profile.revision -AllowUntracked
Write-Host "Runtime source: $source"
