#requires -Version 7.0
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../common/TestFixtures.ps1')
. (Join-Path $PSScriptRoot '../common/ReadyToRun.ps1')
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$fixture = Join-Path $repositoryRoot ('Output/Tests/ReadyToRun/' + [Guid]::NewGuid().ToString('N'))
function Reject([string]$Message, [scriptblock]$Action) {
    try { & $Action | Out-Null } catch {
        if (!$_.Exception.Message.Contains($Message)) { throw }
        return
    }
    throw "Accepted input that should report '$Message'."
}
function Write-Fixture([string]$Path, [string]$Content) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    [IO.File]::WriteAllText($Path, $Content)
}
# Turn an IL assembly into the headers of a precompiled one, independently of the checked code.
function New-Image([string]$Path, [int]$Machine = 0xD11D, [int]$Major = 41, [string]$Signature = 'RTR') {
    $bytes = [IO.File]::ReadAllBytes($assembly)
    $latin1 = [Text.Encoding]::Latin1
    $pattern = $latin1.GetString([byte[]](0x91, 0x7E, 0x33, 0xC5, 0x18, 0xE2, 0x5B, 0xA9))
    $data = $latin1.GetString($bytes).IndexOf($pattern, [StringComparison]::Ordinal)
    if ($data -lt 0) { throw 'The fixture data was not found.' }
    [Text.Encoding]::ASCII.GetBytes("$Signature`0").CopyTo($bytes, $data)
    [BitConverter]::GetBytes([uint16]$Major).CopyTo($bytes, $data + 4)
    $coff = [BitConverter]::ToInt32($bytes, 60) + 4
    [BitConverter]::GetBytes([uint16]$Machine).CopyTo($bytes, $coff)
    $reader = [Reflection.PortableExecutable.PEReader]::new([IO.MemoryStream]::new([IO.File]::ReadAllBytes($assembly)))
    $section = $reader.PEHeaders.SectionHeaders | Where-Object {
        $data -ge $_.PointerToRawData -and $data -lt $_.PointerToRawData + $_.SizeOfRawData }
    $directory = $reader.PEHeaders.CorHeaderStartOffset + 64
    $reader.Dispose()
    [BitConverter]::GetBytes([int]($data - $section.PointerToRawData + $section.VirtualAddress)).CopyTo($bytes, $directory)
    [BitConverter]::GetBytes(8).CopyTo($bytes, $directory + 4)
    [IO.File]::WriteAllBytes($Path, $bytes)
}
try {
    # The settings must follow the locked runtime.
    $product = Join-Path $fixture 'src/Loader'
    $lockPath = Join-Path $fixture 'eng/toolchain.lock.json'
    [void][IO.Directory]::CreateDirectory($product)
    function Write-Lock([string]$Version = '17.4.9', $Major = 41, [string]$Hash = 'a' * 64) {
        Write-Fixture $lockPath (@{ coreclr = @{ version = '17.4.9' }; readyToRun = @{ version = $Version
            imageMajorVersion = $Major; profileSha256 = 'b' * 64; compilerSha256 = @{ 'linux-x64' = $Hash } } } | ConvertTo-Json -Depth 4)
    }
    Write-Lock
    if ((Get-ReadyToRunSettings -RepositoryRoot $product).imageMajorVersion -ne 41) { throw 'Unexpected settings.' }
    Write-Lock -Version '17.4.8'
    Reject 'differs from the locked runtime' { Get-ReadyToRunSettings -RepositoryRoot $product }
    Write-Lock -Major 0
    Reject 'image version' { Get-ReadyToRunSettings -RepositoryRoot $product }
    Write-Lock -Hash 'latest'
    Reject 'SHA-256' { Get-ReadyToRunSettings -RepositoryRoot $product }
    Get-ReadyToRunSettings | Out-Null

    # A package is cached only after its hash matched.
    $package = Join-Path $fixture 'package.zip'
    Write-Fixture (Join-Path $fixture 'content/tools/crossgen2') 'compiler'
    [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $fixture 'content'), $package)
    $requests = [Collections.Generic.List[string]]::new()
    function Invoke-WebRequest([string]$Uri, [string]$OutFile, $MaximumRetryCount, $RetryIntervalSec) {
        $requests.Add($Uri)
        [IO.File]::Copy($package, $OutFile)
    }
    $cache = Join-Path $fixture 'cache'
    Reject 'SHA-256 mismatch' { Install-ReadyToRunPackage -Uri 'https://example.test/a' -Sha256 ('c' * 64) -CacheRoot $cache }
    if (@(Get-ChildItem -LiteralPath $cache -Force).Count) { throw 'A rejected package stayed in the cache.' }
    $hash = (Get-FileHash -LiteralPath $package).Hash.ToLowerInvariant()
    foreach ($attempt in 1..2) {
        $root = Install-ReadyToRunPackage -Uri 'https://example.test/b' -Sha256 $hash -CacheRoot $cache
        if ([IO.File]::ReadAllText((Join-Path $root 'tools/crossgen2')) -cne 'compiler') { throw 'Package content changed.' }
    }
    if (($requests -join ',') -cne 'https://example.test/a,https://example.test/b') { throw 'The cached package was downloaded again.' }

    # Images the runtime would silently ignore are rejected.
    $assembly = Join-Path $fixture 'il.dll'
    Add-Type -OutputAssembly $assembly -TypeDefinition @'
public static class ReadyToRunFixture {
    public static byte[] Data() => new byte[] { 0x91, 0x7E, 0x33, 0xC5, 0x18, 0xE2, 0x5B, 0xA9 };
}
'@
    $image = Join-Path $fixture 'image.dll'
    New-Image $image
    Assert-ReadyToRunImage -Path $image -MajorVersion 41
    Reject 'has ReadyToRun version 41; the locked runtime reads 40' { Assert-ReadyToRunImage -Path $image -MajorVersion 40 }
    New-Image $image -Machine 0xAA64
    Reject 'not precompiled for ARM64 Linux' { Assert-ReadyToRunImage -Path $image -MajorVersion 41 }
    New-Image $image -Signature 'NGN'
    Reject 'no ReadyToRun header' { Assert-ReadyToRunImage -Path $image -MajorVersion 41 }
    $bytes = [IO.File]::ReadAllBytes($assembly)
    [BitConverter]::GetBytes([uint16]0xD11D).CopyTo($bytes, [BitConverter]::ToInt32($bytes, 60) + 4)
    [IO.File]::WriteAllBytes($image, $bytes)
    Reject 'no ReadyToRun code' { Assert-ReadyToRunImage -Path $image -MajorVersion 41 }

    # The compiler sees every loader assembly and only CoreLib from the framework.
    # One root has spaces and one has none: PowerShell expands patterns only in the latter.
    New-Image $image
    $framework = Join-Path $fixture 'framework'
    $loader = Join-Path $fixture 'the loader'
    $work = Join-Path $fixture 'work'
    $calls = Join-Path $fixture 'calls'
    $compiler = Join-Path $fixture 'crossgen2'
    Write-Fixture $compiler @"
#!/usr/bin/env bash
arguments=("`$@")
[[ `$1 == @* ]] && mapfile -t arguments < <(sed 's/^"\(.*\)"`$/\1/' "`${1#@}")
printf '%s\n' "`${arguments[*]}" >> '$calls'
[[ `${arguments[0]} == *"`${READY_TO_RUN_FAILURE:-none}" ]] && { echo 'fixture failure'; exit 3; }
cp '$image' "`${arguments[2]}"
"@
    & chmod +x $compiler
    $files = @{}
    foreach ($file in 'framework/System.Private.CoreLib.dll', 'framework/System.Linq.dll', 'the loader/net6/A.dll',
        'the loader/net6/Loader.runtimeconfig.json', 'the loader/Dependencies/SupportModules/Z.dll') {
        $files[$file] = "original $file"
        Write-Fixture (Join-Path $fixture $file) $files[$file]
    }
    $arguments = @{ FrameworkRoot=$framework; LoaderRoot=$loader; Compiler=$compiler; Profile='/profile.mibc'; MajorVersion=41; WorkRoot=$work }
    function Assert-Untouched([string[]]$Names) {
        foreach ($name in $Names) {
            if ([IO.File]::ReadAllText((Join-Path $fixture $name)) -cne $files[$name]) { throw "Changed '$name'." }
        }
        if (@(Get-ChildItem -LiteralPath $work -Force).Count) { throw 'Temporary images were not removed.' }
    }
    $env:READY_TO_RUN_FAILURE = 'net6/A.dll'
    Reject 'fixture failure' { Invoke-ReadyToRunCompilation @arguments }
    Assert-Untouched $files.Keys
    $env:READY_TO_RUN_FAILURE = $null
    Reject 'the locked runtime reads 42' { $wrong = $arguments.Clone(); $wrong.MajorVersion = 42; Invoke-ReadyToRunCompilation @wrong }
    Assert-Untouched $files.Keys
    Remove-Item -LiteralPath $calls
    Invoke-ReadyToRunCompilation @arguments
    Assert-Untouched 'framework/System.Linq.dll', 'the loader/net6/Loader.runtimeconfig.json'
    foreach ($name in 'framework/System.Private.CoreLib.dll', 'the loader/net6/A.dll', 'the loader/Dependencies/SupportModules/Z.dll') {
        if ((Get-FileHash (Join-Path $fixture $name)).Hash -cne (Get-FileHash $image).Hash) { throw "Did not precompile '$name'." }
    }
    $lines = [IO.File]::ReadAllLines($calls)
    if ($lines.Count -ne 3) { throw 'Unexpected compiler calls.' }
    foreach ($line in $lines) {
        $partial = $line.Contains('--mibc /profile.mibc --partial')
        if ($partial -ne $line.Contains('CoreLib.dll --out') -or !$line.Contains('--targetos linux --targetarch arm64') -or
            !$line.Contains("--reference $framework/*.dll") -or !$line.Contains("--reference $loader/net6/*.dll")) {
            throw "Unexpected compiler arguments: $line"
        }
    }
    Write-Host 'PASS ReadyToRun lock, package cache, image checks, selection and rollback'
} finally {
    $env:READY_TO_RUN_FAILURE = $null
    Remove-TestFixture -Path $fixture
}
