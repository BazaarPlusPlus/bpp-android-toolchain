[CmdletBinding()]
param(
    [string]$AndroidNdkRoot = $env:ANDROID_NDK_ROOT,
    [string]$AndroidSdkRoot = $env:ANDROID_SDK_ROOT,
    [string]$DeviceSerial,
    [int]$AndroidApiLevel = 23,
    [ValidateSet('near', 'elf-tail')][string]$TestKind = 'near'
)

$ErrorActionPreference = "Stop"
if ([string]::IsNullOrWhiteSpace($AndroidNdkRoot)) {
    $AndroidNdkRoot = $env:ANDROID_NDK_HOME
}
if ([string]::IsNullOrWhiteSpace($AndroidNdkRoot)) {
    throw "Set ANDROID_NDK_ROOT or ANDROID_NDK_HOME."
}
if ([string]::IsNullOrWhiteSpace($AndroidSdkRoot)) {
    $AndroidSdkRoot = Split-Path -Parent (Split-Path -Parent ([IO.Path]::GetFullPath($AndroidNdkRoot)))
}

$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot ".."))
$cmakeDirectory = Get-ChildItem -LiteralPath (Join-Path $AndroidSdkRoot "cmake") `
    -Directory -ErrorAction SilentlyContinue |
    Sort-Object { [version]$_.Name } -Descending |
    Select-Object -First 1
if (-not $cmakeDirectory) {
    throw "Install CMake through the Android SDK."
}
$cmake = Join-Path $cmakeDirectory.FullName "bin\cmake.exe"
$ninja = Join-Path $cmakeDirectory.FullName "bin\ninja.exe"
$adb = Join-Path $AndroidSdkRoot "platform-tools\adb.exe"
foreach ($tool in @($cmake, $ninja, $adb)) {
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) {
        throw "Required Android tool was not found at '$tool'."
    }
}

& $adb start-server | Out-Null
if ([string]::IsNullOrWhiteSpace($DeviceSerial)) {
    $devices = @(& $adb devices | Select-Object -Skip 1 | ForEach-Object {
        if ($_ -match '^([^\s]+)\s+device$') { $Matches[1] }
    })
    if ($devices.Count -ne 1) {
        throw "Pass -DeviceSerial when zero or multiple Android devices are connected."
    }
    $DeviceSerial = $devices[0]
}

$abiList = (& $adb -s $DeviceSerial shell getprop ro.product.cpu.abilist).Trim()
if ($LASTEXITCODE -ne 0 -or $abiList -notmatch '(^|,)arm64-v8a(,|$)') {
    throw "The selected device does not advertise arm64-v8a support."
}

$buildRoot = Join-Path $repositoryRoot "build-output\android-near-hook-test"
& $cmake -S $repositoryRoot -B $buildRoot -G Ninja `
    "-DCMAKE_MAKE_PROGRAM=$ninja" `
    "-DCMAKE_TOOLCHAIN_FILE=$AndroidNdkRoot/build/cmake/android.toolchain.cmake" `
    -DANDROID_ABI=arm64-v8a `
    "-DANDROID_PLATFORM=android-$AndroidApiLevel" `
    -DANDROID_STL=c++_static `
    -DCMAKE_BUILD_TYPE=Release `
    -DDOBBY_BUILD_ANDROID_NEAR_HOOK_TEST=ON
if ($LASTEXITCODE -ne 0) { throw "Configuring the Android near-hook test failed." }

$target = if ($TestKind -eq 'elf-tail') { 'dobby_android_elf_tail_test' } else { 'dobby_android_near_hook_test' }
$targets = @($target)
if ($TestKind -eq 'elf-tail') { $targets += 'dobby_elf_tail_fixture' }
& $cmake --build $buildRoot --target @targets
if ($LASTEXITCODE -ne 0) { throw "Building the Android near-hook test failed." }
$testExecutable = Get-ChildItem -LiteralPath $buildRoot -File -Recurse |
    Where-Object Name -eq $target |
    Select-Object -First 1
if (-not $testExecutable) { throw "The Android near-hook test executable was not found." }

$remotePath = "/data/local/tmp/dobby-near-hook-$([guid]::NewGuid().ToString('N'))"
$remoteFixture = "$remotePath.so"
$remoteArchive = "$remotePath.zip"
try {
    & $adb -s $DeviceSerial push $testExecutable.FullName $remotePath | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Pushing the Android near-hook test failed." }
    & $adb -s $DeviceSerial shell chmod 755 $remotePath
    if ($LASTEXITCODE -ne 0) { throw "Preparing the Android near-hook test failed." }
    if ($TestKind -eq 'elf-tail') {
        $fixture = Join-Path $buildRoot 'libdobby_elf_tail_fixture.so'
        $unaligned = Join-Path $buildRoot 'elf-tail-unaligned.zip'
        $aligned = Join-Path $buildRoot 'elf-tail-aligned.zip'
        $buildTools = Get-ChildItem -LiteralPath (Join-Path $AndroidSdkRoot 'build-tools') -Directory |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'zipalign.exe') } |
            Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
        if (!$buildTools) { throw 'Install Android build-tools for the direct APK mapping fixture.' }
        [IO.File]::Delete($unaligned)
        $zip = [IO.Compression.ZipFile]::Open($unaligned, [IO.Compression.ZipArchiveMode]::Create)
        try {
            $entry = $zip.CreateEntry('lib/arm64-v8a/fixture.so', [IO.Compression.CompressionLevel]::NoCompression)
            $input = [IO.File]::OpenRead($fixture)
            $output = $entry.Open()
            try { $input.CopyTo($output) } finally { $input.Dispose(); $output.Dispose() }
        } finally { $zip.Dispose() }
        & (Join-Path $buildTools.FullName 'zipalign.exe') -P 16 -f 4 $unaligned $aligned
        if ($LASTEXITCODE -ne 0) { throw 'Aligning the ELF fixture archive failed.' }
        & $adb -s $DeviceSerial push $fixture $remoteFixture | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Pushing the ELF fixture failed.' }
        & $adb -s $DeviceSerial push $aligned $remoteArchive | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Pushing the ELF archive failed.' }
        foreach ($mode in @('functional', 'failures', 'recovery', 'concurrent', 'claims', 'live', 'boundaries')) {
            $output = (& $adb -s $DeviceSerial shell "timeout 45 $remotePath $remoteFixture $mode") -join "`n"
            if ($LASTEXITCODE -ne 0 -or $output -notmatch '^PASS ') { throw "ELF tail $mode failed.`n$output" }
            Write-Host $output
        }
        $output = (& $adb -s $DeviceSerial shell "timeout 45 $remotePath $remoteArchive!/lib/arm64-v8a/fixture.so functional") -join "`n"
        if ($LASTEXITCODE -ne 0 -or $output -notmatch '^PASS ') { throw "Direct APK ELF tail failed.`n$output" }
    } else {
        $output = (& $adb -s $DeviceSerial shell $remotePath) -join "`n"
        if ($LASTEXITCODE -ne 0 -or $output -notmatch 'Dobby Android near-hook test passed') {
            throw "The Android near-hook test failed.`n$output"
        }
    }
    Write-Host $output
}
finally {
    & $adb -s $DeviceSerial shell rm -f $remotePath $remoteFixture $remoteArchive 2>$null | Out-Null
}
