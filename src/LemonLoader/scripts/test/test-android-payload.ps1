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
    foreach ($file in $script:LoaderFiles + $script:UnusedLoaderFiles) { Add-File $file }
    if (@($script:LoaderFiles | Where-Object { $_ -in $script:UnusedLoaderFiles }).Count) { throw 'A required file is also removed.' }
    Remove-UnusedLoaderFiles -LoaderRoot $fixture
    Assert-LoaderFiles -LoaderRoot $fixture
    Remove-UnusedLoaderFiles -LoaderRoot $fixture # Absent files are not an error.

    foreach ($file in @('net6/AsmResolver.dll', 'net6/nested/Extra.dll', 'net6/melonloader.dll', 'Dependencies/SupportModules/Mono.dll', 'Dependencies/Extra.dll')) {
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
