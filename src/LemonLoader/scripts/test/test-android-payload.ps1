#requires -Version 7.0
$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$fixture = Join-Path $repositoryRoot ('Output/Tests/Android Payload/' + [Guid]::NewGuid().ToString('N'))
. (Join-Path $PSScriptRoot '../common/TestFixtures.ps1')
. (Join-Path $PSScriptRoot '../common/AndroidPayload.ps1')
function Add-File([string]$Path) {
    $target = Join-Path $fixture $Path
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
    [IO.File]::WriteAllText($target, 'fixture')
}
function Reject([string]$Message, [switch]$AllowSymbols) {
    try { Assert-LoaderFiles -LoaderRoot $fixture -AllowSymbols:$AllowSymbols } catch {
        if (!$_.Exception.Message.Contains($Message)) { throw }
        return
    }
    throw "Accepted loader files that should report '$Message'."
}
try {
    if ($script:UnusedDotnetFrameworkFiles.Count -ne 92 -or
        @($script:UnusedDotnetFrameworkFiles | Sort-Object -Unique).Count -ne 92) { throw 'Framework trim list changed.' }
    $ordered = [string[]]$script:UnusedDotnetFrameworkFiles.Clone()
    [Array]::Sort($ordered, [StringComparer]::Ordinal)
    if (($ordered -join ',') -cne ($script:UnusedDotnetFrameworkFiles -join ',')) { throw 'Unsorted framework trim list.' }
    foreach ($file in $script:UnusedDotnetFrameworkFiles + $script:RequiredDotnetFrameworkFiles + 'Future.dll') {
        Add-File "framework/$file"
    }
    $framework = Join-Path $fixture 'framework'
    try { Assert-DotnetFrameworkFiles $framework; throw 'Accepted untrimmed framework.' }
    catch { if ($_.Exception.Message -notlike 'Unused framework file*') { throw } }
    Remove-UnusedDotnetFrameworkFiles $framework
    Remove-UnusedDotnetFrameworkFiles $framework
    Assert-DotnetFrameworkFiles $framework
    foreach ($file in @('System.Text.Encoding.CodePages.dll', 'Microsoft.Win32.Registry.dll',
        'System.Security.Principal.Windows.dll', 'System.Security.AccessControl.dll')) {
        if ($file -cnotin $script:UnusedDotnetFrameworkFiles -or (Test-Path (Join-Path $framework $file))) {
            throw "Unexpected Android framework dependency: $file"
        }
    }
    if (!(Test-Path (Join-Path $framework 'Future.dll'))) { throw 'Removed unknown framework file.' }
    Remove-Item (Join-Path $framework 'System.Net.Quic.dll')
    try { Assert-DotnetFrameworkFiles $framework; throw 'Accepted missing framework dependency.' }
    catch { if ($_.Exception.Message -notlike 'Missing required framework file: System.Net.Quic.dll') { throw } }
    foreach ($file in @('net6/Iced.dll', 'net6/Newtonsoft.Json.dll')) {
        if ($file -cnotin $script:UnusedLoaderFiles) { throw "Expected loader trim: $file" }
    }

    # Direct Interop project references also copy XML docs and a desktop scanner dependency.
    foreach ($file in @('net6/Il2CppInterop.Common.xml', 'net6/Il2CppInterop.Runtime.xml',
        'net6/Il2CppInterop.HarmonySupport.xml', 'net6/TerraFX.Interop.Windows.dll')) { Add-File $file }
    foreach ($file in $script:LoaderFiles + $script:UnusedLoaderFiles) { Add-File $file }
    if (@($script:LoaderFiles | Where-Object { $_ -in $script:UnusedLoaderFiles }).Count) { throw 'A required file is also removed.' }
    Remove-UnusedLoaderFiles -LoaderRoot $fixture
    Assert-LoaderFiles -LoaderRoot $fixture
    Remove-UnusedLoaderFiles -LoaderRoot $fixture # Absent files are not an error.

    foreach ($file in @('net6/AssetsTools.NET.dll', 'net6/AssetRipper.Primitives.dll', 'net6/Il2CppInterop.Unknown.xml', 'net6/AsmResolver.dll', 'net6/nested/Extra.dll', 'net6/melonloader.dll', 'Dependencies/SupportModules/Mono.dll', 'Dependencies/Extra.dll')) {
        # A case variant is the same file on a case-insensitive file system.
        if (Test-Path -LiteralPath (Join-Path $fixture $file)) { continue }
        Add-File $file
        Reject "Unexpected: $file"
        Remove-Item -LiteralPath (Join-Path $fixture $file)
    }
    Add-File 'net6/MelonLoader.pdb'
    Reject 'Unexpected: net6/MelonLoader.pdb'
    Assert-LoaderFiles -LoaderRoot $fixture -AllowSymbols
    Remove-Item -LiteralPath (Join-Path $fixture 'net6/Tomlet.dll')
    Reject 'Missing: net6/Tomlet.dll' -AllowSymbols
    Remove-Item -LiteralPath (Join-Path $fixture 'Dependencies') -Recurse
    Reject 'Dependencies/SupportModules/Il2Cpp.dll'
    Write-Host 'PASS Android loader files: unused output removal, unexpected, missing, nested and symbol files'
} finally {
    Remove-TestFixture -Path $fixture
}
