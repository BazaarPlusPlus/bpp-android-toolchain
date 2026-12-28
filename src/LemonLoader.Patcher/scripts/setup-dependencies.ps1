[CmdletBinding()]
param([string]$Il2CppInteropSourceRoot)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common/Dependencies.ps1')
$dependency = Get-InteropDependency -SourceRoot $Il2CppInteropSourceRoot
Write-Host "Il2CppInterop @ $($dependency.Revision): $($dependency.SourceRoot)"
