$ErrorActionPreference = 'Stop'
$fixture = (New-TemporaryFile).FullName
Remove-Item $fixture
$zip = 'bpp-android-loader-arm64.zip'
$tar = 'bpp-android-patcher-linux-x64.tar.gz'
function Emit { & "$fixture/eng/emit-manifest.ps1" -Directory $fixture }
function Reject([string]$Reason) {
    try { Emit } catch {
        if (!$_.Exception.Message.Contains($Reason)) { throw }
        if ((Get-Content "$fixture/toolchain-manifest.json" -Raw) -cne $original) { throw 'Rejection changed the manifest.' }
        return
    }
    throw "Accepted invalid fixture: $Reason"
}
function Package {
    $loader | ConvertTo-Json | Set-Content "$fixture/lemonloader-release.json"
    Compress-Archive "$fixture/lemonloader-release.json" "$fixture/$zip" -Force
    $patcher | ConvertTo-Json | Set-Content "$fixture/Tools/Il2CppInterop/lemonloader-il2cppinterop.json"
    & tar -czf "$fixture/$tar" -C $fixture Tools
    if ($LASTEXITCODE) { throw 'Fixture tar failed.' }
    foreach ($name in @($zip,$tar)) {
        $sum = (& shasum -a 256 "$fixture/$name").Split(' ')[0]
        "$sum  $name" | Set-Content "$fixture/$name.sha256"
    }
}
try {
    New-Item -ItemType Directory -Force "$fixture/eng","$fixture/Tools/Il2CppInterop" | Out-Null
    Copy-Item "$PSScriptRoot/emit-manifest.ps1" "$fixture/eng"
    '{"coreclr":{"version":"17.4.9","rid":"android-arm64"}}' | Set-Content "$fixture/eng/toolchain.lock.json"
    '3.7.19' | Set-Content "$fixture/VERSION"
    git init -q $fixture
    git -C $fixture -c user.name=Test -c user.email=test@example.org commit -qm fixture --allow-empty
    $head = git -C $fixture rev-parse HEAD
    $loader = @{formatVersion=3;version='3.7.19';managedRuntimeVersion='17.4.9';runtimeRid='android-arm64';developmentBuild=$false}
    $patcher = @{patcherVersion='3.7.19';patcherCommit=$head}
    Package
    Emit
    $original = Get-Content "$fixture/toolchain-manifest.json" -Raw
    $m = $original | ConvertFrom-Json
    if ($m.schemaVersion -ne 1 -or $m.version -cne '3.7.19' -or $m.tag -cne 'v3.7.19' -or
        $m.commit -cne $head -or $m.loader.managedRuntimeVersion -cne '17.4.9' -or
        $m.loader.file -cne $zip -or $m.patcher.file -cne $tar) { throw 'Incorrect release identity.' }
    foreach ($a in @($m.loader,$m.patcher)) {
        $file = "$fixture/$($a.file)"
        if ($a.size -ne (Get-Item $file).Length -or $a.sha256 -cne (& shasum -a 256 $file).Split(' ')[0]) { throw 'Incorrect artifact identity.' }
        $line = Get-Content "$file.sha256"
        ('0' * 64 + "  $($a.file)") | Set-Content "$file.sha256"
        Reject 'SHA-256'
        $line | Set-Content "$file.sha256"
    }
    '3.7' | Set-Content "$fixture/VERSION"
    Reject 'Invalid VERSION'
    '3.7.19' | Set-Content "$fixture/VERSION"
    $patcher.patcherVersion='3.7.18'
    Package
    Reject 'Patcher release'
    $patcher.patcherVersion='3.7.19'
    $loader.version='4.7.19'
    Package
    Reject 'Loader release'
    $loader.version='3.7.19'
    $loader.developmentBuild=$true
    Package
    Reject 'Loader release'
    $loader.developmentBuild=$false
    $loader.managedRuntimeVersion='17.4.8'
    Package
    Reject 'Loader release'
    Write-Host 'PASS manifest identity, checksums, mismatches and preserved output'
} finally { Remove-Item -LiteralPath $fixture -Recurse -Force }
