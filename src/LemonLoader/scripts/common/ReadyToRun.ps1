# Precompile staged assemblies with the crossgen2 released with the locked runtime.
# The runtime ignores an image of another ReadyToRun version without an error and
# compiles its methods at run time, so the produced images are checked here.

# Everything else in the framework stays IL: the full set would add about 10 MB compressed.
$script:ReadyToRunFrameworkFiles = @('System.Private.CoreLib.dll')

function Get-ReadyToRunSettings {
    param([string]$RepositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..')))
    $lock = Get-Content (Join-Path $RepositoryRoot '../../eng/toolchain.lock.json') -Raw | ConvertFrom-Json
    $settings = $lock.readyToRun
    if ($null -eq $settings -or $settings.version -cne $lock.coreclr.version) {
        throw 'The ReadyToRun compiler version differs from the locked runtime.'
    }
    if ($settings.imageMajorVersion -isnot [long] -or $settings.imageMajorVersion -lt 1) {
        throw 'Invalid ReadyToRun image version.'
    }
    foreach ($hash in @($settings.profileSha256) + @($settings.compilerSha256.PSObject.Properties.Value)) {
        if ($hash -cnotmatch '^[0-9a-f]{64}$') { throw 'Invalid ReadyToRun package SHA-256.' }
    }
    return $settings
}

function Install-ReadyToRunPackage {
    param([Parameter(Mandatory)][string]$Uri, [Parameter(Mandatory)][string]$Sha256,
        [Parameter(Mandatory)][string]$CacheRoot)
    $destination = Join-Path ([IO.Path]::GetFullPath($CacheRoot)) $Sha256
    if (Test-Path -LiteralPath $destination -PathType Container) { return $destination }
    $staging = "$destination.download-$([Guid]::NewGuid().ToString('N'))"
    [void][IO.Directory]::CreateDirectory($staging)
    try {
        $archive = Join-Path $staging 'package.zip'
        Invoke-WebRequest -Uri $Uri -OutFile $archive -MaximumRetryCount 3 -RetryIntervalSec 5
        $hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($hash -cne $Sha256) { throw "ReadyToRun package SHA-256 mismatch: expected $Sha256, got $hash." }
        $package = Join-Path $staging 'package'
        Expand-Archive -LiteralPath $archive -DestinationPath $package
        [IO.Directory]::Move($package, $destination)
    } finally {
        Remove-Item -LiteralPath $staging -Recurse -Force
    }
    return $destination
}

function Get-ReadyToRunTools {
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][string]$CacheRoot)
    $hostRid = if ($IsMacOS) { 'osx' } else { 'linux' }
    $hostRid += "-$([Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant())"
    $compilerHash = $Settings.compilerSha256.$hostRid
    if (!$compilerHash) { throw "No locked ReadyToRun compiler for host '$hostRid'." }
    $feed = 'https://api.nuget.org/v3-flatcontainer'
    $packages = @{
        compiler = @("microsoft.netcore.app.crossgen2.$hostRid", $compilerHash)
        # The official runtime package carries the profile that Microsoft compiles CoreLib with.
        profile = @('microsoft.netcore.app.runtime.android-arm64', $Settings.profileSha256)
    }
    $roots = @{}
    foreach ($name in $packages.Keys) {
        $id, $hash = $packages[$name]
        $uri = "$feed/$id/$($Settings.version)/$id.$($Settings.version).nupkg"
        $roots[$name] = Install-ReadyToRunPackage -Uri $uri -Sha256 $hash -CacheRoot $CacheRoot
    }
    $compiler = Join-Path $roots.compiler 'tools/crossgen2'
    & chmod +x $compiler
    if ($LASTEXITCODE) { throw 'Could not make the ReadyToRun compiler executable.' }
    return @{ Compiler = $compiler; Profile = Join-Path $roots.profile 'tools/StandardOptimizationData.mibc' }
}

function Assert-ReadyToRunImage {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][int]$MajorVersion)
    $name = [IO.Path]::GetFileName($Path)
    $stream = [IO.File]::OpenRead($Path)
    try {
        $pe = [Reflection.PortableExecutable.PEReader]::new($stream)
        try {
            # ARM64 (0xAA64) combined with the Linux override (0x7B79), which Android shares.
            if ([int]$pe.PEHeaders.CoffHeader.Machine -ne 0xD11D) { throw "'$name' is not precompiled for ARM64 Linux." }
            $directory = $pe.PEHeaders.CorHeader.ManagedNativeHeaderDirectory
            if ($directory.Size -eq 0) { throw "'$name' has no ReadyToRun code." }
            $header = $pe.GetSectionData($directory.RelativeVirtualAddress).GetReader()
            if ($header.ReadUInt32() -ne 0x00525452) { throw "'$name' has no ReadyToRun header." }
            $major = $header.ReadUInt16()
            if ($major -ne $MajorVersion) {
                throw "'$name' has ReadyToRun version $major; the locked runtime reads $MajorVersion."
            }
        } finally { $pe.Dispose() }
    } finally { $stream.Dispose() }
}

function Invoke-ReadyToRunCompilation {
    param(
        [Parameter(Mandatory)][string]$FrameworkRoot,
        [Parameter(Mandatory)][string]$LoaderRoot,
        [Parameter(Mandatory)][string]$Compiler,
        [Parameter(Mandatory)][string]$Profile,
        [Parameter(Mandatory)][int]$MajorVersion,
        [Parameter(Mandatory)][string]$WorkRoot
    )
    $references = @(
        foreach ($root in @($FrameworkRoot, (Join-Path $LoaderRoot 'net6'))) { '--reference'; Join-Path $root '*.dll' }
    )
    $inputs = @(
        foreach ($file in $script:ReadyToRunFrameworkFiles) {
            # Only the methods in the profile: they cover startup at a third of the size.
            @{ Path = Join-Path $FrameworkRoot $file; Options = @('--mibc', $Profile, '--partial') }
        }
        Get-ChildItem -LiteralPath $LoaderRoot -Recurse -File -Filter '*.dll' | Sort-Object FullName |
            ForEach-Object { @{ Path = $_.FullName; Options = @() } }
    )
    $work = Join-Path ([IO.Path]::GetFullPath($WorkRoot)) ([Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($work)
    try {
        # Replace the staged files only after every assembly compiled.
        for ($index = 0; $index -lt $inputs.Count; $index++) {
            $item = $inputs[$index]
            $item.Output = Join-Path $work "$index/$([IO.Path]::GetFileName($item.Path))"
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($item.Output))
            # PowerShell would expand the reference patterns on a command line.
            $response = Join-Path $work 'arguments.rsp'
            [IO.File]::WriteAllLines($response, [string[]](@($item.Path, '--out', $item.Output) + $references +
                $item.Options + @('--targetos', 'linux', '--targetarch', 'arm64', '--optimize') |
                ForEach-Object { '"' + $_ + '"' }))
            $log = & $Compiler "@$response" 2>&1
            if ($LASTEXITCODE) { throw "Precompiling '$($item.Path)' failed:`n$($log -join "`n")" }
            Assert-ReadyToRunImage -Path $item.Output -MajorVersion $MajorVersion
        }
        foreach ($item in $inputs) { [IO.File]::Move($item.Output, $item.Path, $true) }
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}
