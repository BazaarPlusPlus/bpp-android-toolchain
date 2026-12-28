# The complete contents of runtime/loader/net6 and runtime/loader/Dependencies in an Android package.
# A new managed dependency must be added here deliberately; anything else stops the build.
$script:LoaderFiles = @(
    'Dependencies/SupportModules/Il2Cpp.dll'
    'net6/0Harmony.dll'
    'net6/AssetRipper.Primitives.dll'
    'net6/AssetsTools.NET.dll'
    'net6/Iced.dll'
    'net6/Il2CppInterop.Common.dll'
    'net6/Il2CppInterop.HarmonySupport.dll'
    'net6/Il2CppInterop.Runtime.dll'
    'net6/Java.Interop.dll'
    'net6/MelonLoader.dll'
    'net6/MelonLoader.NativeHost.dll'
    'net6/MelonLoader.runtimeconfig.json'
    'net6/Mono.Cecil.dll'
    'net6/MonoMod.RuntimeDetour.dll'
    'net6/MonoMod.Utils.dll'
    'net6/Newtonsoft.Json.dll'
    'net6/Tomlet.dll'
)

# Build output that nothing on Android loads. Most of it arrives as transitive package content.
$script:UnusedLoaderFiles = @(
    # Build tools, documentation and host metadata; the native host supplies its own assembly list.
    foreach ($directory in @('net6', 'Dependencies/SupportModules')) {
        # The generator's executable has an extension only when it was built on Windows.
        foreach ($suffix in @('.exe', '', '.dll', '.deps.json', '.runtimeconfig.json')) {
            "$directory/JniEnvironmentGenerator$suffix"
        }
    }
    'Dependencies/SupportModules/Il2Cpp.deps.json'
    'net6/MelonLoader.deps.json'
    'net6/MelonLoader.NativeHost.deps.json'
    'net6/MelonLoader.xml'
    # Il2CppInterop.Runtime uses TerraFX only for its Windows signature scanner.
    'Dependencies/SupportModules/TerraFX.Interop.Windows.dll'
    'Dependencies/SupportModules/Microsoft.Extensions.Logging.Abstractions.dll'
    # Shadowed by the shared runtime.
    'net6/Microsoft.Extensions.Configuration.dll'
    'net6/Microsoft.Extensions.Configuration.Abstractions.dll'
    'net6/Microsoft.Extensions.DependencyInjection.dll'
    'net6/Microsoft.Extensions.DependencyInjection.Abstractions.dll'
    'net6/Microsoft.Extensions.Logging.dll'
    'net6/Microsoft.Extensions.Logging.Abstractions.dll'
    'net6/Microsoft.Extensions.Options.dll'
    'net6/Microsoft.Extensions.Primitives.dll'
    # Referenced by no packaged assembly.
    'net6/IndexRange.dll'
    'net6/Microsoft.Bcl.Memory.dll'
    'net6/Mono.Cecil.Mdb.dll'
    'net6/Mono.Cecil.Pdb.dll'
    'net6/Mono.Cecil.Rocks.dll'
    'net6/MonoMod.dll'
    'net6/System.Configuration.ConfigurationManager.dll'
    'net6/System.Diagnostics.EventLog.dll'
    'net6/System.Security.Cryptography.ProtectedData.dll'
    'net6/System.Security.Permissions.dll'
    'net6/System.Windows.Extensions.dll'
)

function Remove-UnusedLoaderFiles {
    param([Parameter(Mandatory)][string]$LoaderRoot)
    foreach ($file in $script:UnusedLoaderFiles) {
        $path = Join-Path $LoaderRoot $file
        if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
    }
}

function Assert-LoaderFiles {
    param(
        [Parameter(Mandatory)][string]$LoaderRoot,
        # Debug packages also carry symbols.
        [switch]$AllowSymbols
    )
    $root = [IO.Path]::GetFullPath($LoaderRoot)
    $actual = @(foreach ($directory in @('net6', 'Dependencies')) {
        $path = Join-Path $root $directory
        if (Test-Path -LiteralPath $path -PathType Container) {
            Get-ChildItem -LiteralPath $path -Recurse -File -Force |
                ForEach-Object { [IO.Path]::GetRelativePath($root, $_.FullName).Replace('\', '/') }
        }
    })
    $unexpected = @($actual | Where-Object {
        $_ -cnotin $script:LoaderFiles -and !($AllowSymbols -and $_.EndsWith('.pdb', [StringComparison]::Ordinal))
    } | Sort-Object)
    $missing = @($script:LoaderFiles | Where-Object { $_ -cnotin $actual })
    if ($unexpected.Count -or $missing.Count) {
        throw ("The staged loader files do not match scripts/common/AndroidPayload.ps1. " +
            "Unexpected: $(if ($unexpected.Count) { $unexpected -join ', ' } else { 'none' }). " +
            "Missing: $(if ($missing.Count) { $missing -join ', ' } else { 'none' }).")
    }
}
