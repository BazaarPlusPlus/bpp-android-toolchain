#requires -Version 7.3
[CmdletBinding()]
param([string]$Directory = (Join-Path $PSScriptRoot '../artifacts'))
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$version = (Get-Content "$root/VERSION" -Raw).Trim()
if ($version -cnotmatch '^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$') { throw 'Invalid VERSION.' }
$commit = & git -C $root rev-parse HEAD
if ($LASTEXITCODE -or $commit -cnotmatch '^[a-f0-9]{40}$') { throw 'Missing Git commit.' }
$coreclr = (Get-Content "$root/eng/toolchain.lock.json" -Raw | ConvertFrom-Json).coreclr
$Directory = (Resolve-Path -LiteralPath $Directory).Path

function Read-Artifact([string]$Name) {
    $file = Get-Item -LiteralPath (Join-Path $Directory $Name)
    $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    if ((Get-Content -LiteralPath "$($file.FullName).sha256" -Raw).TrimEnd() -cne "$hash  $Name") {
        throw "Invalid SHA-256 sidecar for $Name."
    }
    return [ordered]@{ file=$Name; sha256=$hash; size=$file.Length }
}

$loader = Read-Artifact 'bpp-android-loader-arm64.zip'
$patcher = Read-Artifact 'bpp-android-patcher-linux-x64.tar.gz'
$zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $Directory $loader.file))
try {
    $reader = [IO.StreamReader]::new($zip.GetEntry('lemonloader-release.json').Open())
    try { $release = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
} finally { $zip.Dispose() }
if ($release.version -cne $version -or $release.formatVersion -ne 3 -or
    $release.developmentBuild -isnot [bool] -or $release.developmentBuild -or
    $release.managedRuntimeVersion -cne $coreclr.version -or $release.runtimeRid -cne $coreclr.rid) {
    throw 'Loader release metadata mismatch.'
}
$loader.managedRuntimeVersion = $release.managedRuntimeVersion

# Read the bundled identity without executing a Linux binary on the host.
$metadata = & tar -xOzf (Join-Path $Directory $patcher.file) Tools/Il2CppInterop/lemonloader-il2cppinterop.json
if ($LASTEXITCODE) { throw 'Missing Patcher metadata.' }
$identity = ($metadata -join "`n") | ConvertFrom-Json
if ($identity.patcherVersion -cne $version -or $identity.patcherCommit -cne $commit) {
    throw 'Patcher release metadata mismatch.'
}
[ordered]@{
    schemaVersion = 1
    version = $version
    tag = "v$version"
    commit = $commit
    coreclr = $coreclr
    loader = $loader
    patcher = $patcher
} | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath "$Directory/toolchain-manifest.json" -Encoding utf8
