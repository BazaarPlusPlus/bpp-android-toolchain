[CmdletBinding()]
param(
    [ValidatePattern('^v[0-9]+\.[0-9]+\.[0-9]+(?:[-.][A-Za-z0-9.-]+)?$')]
    [string]$Version
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Formats.Tar

$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))
$expected = 'v' + (Get-Content (Join-Path $repositoryRoot '../../VERSION') -Raw).Trim()
if ($Version -and $Version -cne $expected) { throw 'Package version differs from VERSION.' }
$Version = $expected
$releaseRoot = Join-Path $repositoryRoot "Output/Releases"
$packageBase = Join-Path $repositoryRoot "Output/Packages"
$packageRoot = Join-Path $packageBase $Version

. (Join-Path $PSScriptRoot 'common/Paths.ps1')

function Get-RequiredEntries {
    return @(
        "LICENSE",
        "NOTICE",
        "LemonLoader.Patcher.CLI",
        "Tools/Il2CppInterop/Il2CppInterop.CLI.dll",
        "Tools/Il2CppInterop/lemonloader-il2cppinterop.json"
    )
}

function Assert-PublishTree([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        throw "Published runtime 'linux-x64' was not found at '$Path'."
    }
    foreach ($relativePath in Get-RequiredEntries) {
        $required = Join-Path $Path ($relativePath.Replace('/', [IO.Path]::DirectorySeparatorChar))
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
            throw "Published runtime 'linux-x64' is missing '$relativePath'."
        }
    }
    $bundledRelease = Get-ChildItem -LiteralPath $Path -Recurse -File -Force |
        Where-Object Name -in @("bpp-android-loader-arm64.zip", "LemonLoader-Android-arm64.zip") |
        Select-Object -First 1
    if ($null -ne $bundledRelease) {
        throw "Patcher release must not contain '$($bundledRelease.FullName)'."
    }
    $forbiddenDirectory = Get-ChildItem -LiteralPath $Path -Recurse -Directory -Force |
        Where-Object Name -in @(".cpp2il", ".tools", "Il2CppAssemblies") |
        Select-Object -First 1
    if ($null -ne $forbiddenDirectory) {
        throw "Patcher release contains generated directory '$($forbiddenDirectory.FullName)'."
    }
}

function New-LinuxArchive([string]$SourceRoot, [string]$Destination) {
    $regularMode = [System.IO.UnixFileMode](
        [System.IO.UnixFileMode]::UserRead -bor [System.IO.UnixFileMode]::UserWrite -bor
        [System.IO.UnixFileMode]::GroupRead -bor [System.IO.UnixFileMode]::OtherRead)
    $executableMode = [System.IO.UnixFileMode](
        $regularMode -bor [System.IO.UnixFileMode]::UserExecute -bor
        [System.IO.UnixFileMode]::GroupExecute -bor [System.IO.UnixFileMode]::OtherExecute)
    $timestamp = [DateTimeOffset]::new(2020, 1, 1, 0, 0, 0, [TimeSpan]::Zero)

    $fileOutput = [IO.File]::Create($Destination)
    try {
        $gzip = [IO.Compression.GZipStream]::new(
            $fileOutput,
            [IO.Compression.CompressionLevel]::Optimal,
            $true)
        try {
            $writer = [System.Formats.Tar.TarWriter]::new(
                $gzip,
                [System.Formats.Tar.TarEntryFormat]::Gnu,
                $true)
            try {
                foreach ($path in Get-ChildItem -LiteralPath $SourceRoot -Recurse -File -Force |
                             Sort-Object {
                                 [IO.Path]::GetRelativePath($SourceRoot, $_.FullName).Replace('\', '/')
                             }) {
                    $relativePath = [IO.Path]::GetRelativePath(
                        $SourceRoot,
                        $path.FullName).Replace('\', '/')
                    # Some readers interpret GNU access times as USTAR path prefixes.
                    # Use GNU long-name extensions only for names over the USTAR field limit.
                    $type = [System.Formats.Tar.TarEntryType]::RegularFile
                    if ([Text.Encoding]::UTF8.GetByteCount($relativePath) -le 100) {
                        $entry = [System.Formats.Tar.UstarTarEntry]::new($type, $relativePath)
                    } else {
                        $entry = [System.Formats.Tar.GnuTarEntry]::new($type, $relativePath)
                        $entry.AccessTime = $timestamp
                        $entry.ChangeTime = $timestamp
                    }
                    $entry.Mode = if ($relativePath -ceq 'LemonLoader.Patcher.CLI') {
                        $executableMode
                    }
                    else {
                        $regularMode
                    }
                    $entry.ModificationTime = $timestamp
                    $entry.Uid = 0
                    $entry.Gid = 0
                    $entry.UserName = "root"
                    $entry.GroupName = "root"
                    $input = [IO.File]::OpenRead($path.FullName)
                    try {
                        $entry.DataStream = $input
                        $writer.WriteEntry($entry)
                    }
                    finally {
                        $input.Dispose()
                    }
                }
            }
            finally {
                $writer.Dispose()
            }
        }
        finally {
            $gzip.Dispose()
        }
    }
    finally {
        $fileOutput.Dispose()
    }
}

function Read-LinuxArchive([string]$Path) {
    $fileInput = [IO.File]::OpenRead($Path)
    try {
        $gzip = [IO.Compression.GZipStream]::new(
            $fileInput,
            [IO.Compression.CompressionMode]::Decompress,
            $true)
        try {
            $reader = [System.Formats.Tar.TarReader]::new($gzip, $true)
            try {
                while ($null -ne ($entry = $reader.GetNextEntry($false))) {
                    [pscustomobject]@{
                        Name = $entry.Name.Replace('\', '/')
                        Mode = $entry.Mode
                    }
                }
            }
            finally {
                $reader.Dispose()
            }
        }
        finally {
            $gzip.Dispose()
        }
    }
    finally {
        $fileInput.Dispose()
    }
}

Assert-ChildPath -Path $packageRoot -Parent $packageBase
if (Test-Path -LiteralPath $packageRoot) {
    Remove-Item -LiteralPath $packageRoot -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $packageRoot | Out-Null

try {
    $runtimeRoot = Join-Path $releaseRoot 'linux-x64/CLI'
    Assert-PublishTree -Path $runtimeRoot
    $asset = Join-Path $packageRoot 'bpp-android-patcher-linux-x64.tar.gz'
    New-LinuxArchive -SourceRoot $runtimeRoot -Destination $asset
    $archiveEntries = @(Read-LinuxArchive -Path $asset)
    foreach ($required in Get-RequiredEntries) {
        if ($required -cnotin $archiveEntries.Name) {
            throw "Archive '$asset' is missing '$required'."
        }
    }
    $cli = $archiveEntries | Where-Object Name -CEQ 'LemonLoader.Patcher.CLI'
    if (($cli.Mode -band [System.IO.UnixFileMode]::UserExecute) -eq 0) {
        throw "Archive '$asset' does not mark the CLI executable."
    }

    $hash = (Get-FileHash -LiteralPath $asset -Algorithm SHA256).Hash.ToLowerInvariant()
    $line = "$hash  $([IO.Path]::GetFileName($asset))`n"
    [IO.File]::WriteAllText("$asset.sha256", $line, [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $packageRoot 'SHA256SUMS.txt'), $line, [Text.Encoding]::ASCII)
    Write-Host "Packaged LemonLoader.Patcher $Version at $asset"
}
catch {
    if (Test-Path -LiteralPath $packageRoot) {
        Remove-Item -LiteralPath $packageRoot -Recurse -Force
    }
    throw
}
