# The complete contents of runtime/loader/net6 and runtime/loader/Dependencies in an Android package.
# A new managed dependency must be added here deliberately; anything else stops the build.
$script:LoaderFiles = @(
    'Dependencies/SupportModules/Il2Cpp.dll'
    'net6/0Harmony.dll'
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
    'net6/Tomlet.dll'
)

# Build output that nothing on Android loads. Most of it arrives as transitive package content.
$script:UnusedLoaderFiles = @(
    # x86 scanner dependency and the JSON library supplied by BPP UserLibs.
    'net6/Iced.dll'
    'net6/Newtonsoft.Json.dll'
    # Build tools, documentation and host metadata; the native host supplies its own assembly list.
    foreach ($directory in @('net6', 'Dependencies/SupportModules')) {
        foreach ($suffix in @('', '.dll', '.deps.json', '.runtimeconfig.json')) {
            "$directory/JniEnvironmentGenerator$suffix"
        }
    }
    'Dependencies/SupportModules/Il2Cpp.deps.json'
    'net6/MelonLoader.deps.json'
    'net6/MelonLoader.NativeHost.deps.json'
    'net6/MelonLoader.xml'
    'net6/Il2CppInterop.Common.xml'
    'net6/Il2CppInterop.Runtime.xml'
    'net6/Il2CppInterop.HarmonySupport.xml'
    # Il2CppInterop.Runtime uses TerraFX only for its Windows signature scanner.
    'net6/TerraFX.Interop.Windows.dll'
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

# Android CoreCLR 11.0.0-def004750b53. AssemblyRefs and used type forwards from
# Loader, BPP e4c1e2bc Android/Updater/UserLibs, publisher 13659 and play 13670.
# Framework AssemblyRefs were compared again for 11.0.1.
# ImageSharp is retired. The Windows Steam lookup is compiled out on Android.
# Unknown additions stay in the package until the next audit.
$script:UnusedDotnetFrameworkFiles = @(
    'Microsoft.CSharp.dll'
    'Microsoft.Extensions.Caching.Abstractions.dll'
    'Microsoft.Extensions.Configuration.Abstractions.dll'
    'Microsoft.Extensions.Diagnostics.Abstractions.dll'
    'Microsoft.Extensions.FileProviders.Abstractions.dll'
    'Microsoft.Extensions.Hosting.Abstractions.dll'
    'Microsoft.Extensions.Options.dll'
    'Microsoft.Extensions.Primitives.dll'
    'Microsoft.VisualBasic.Core.dll'
    'Microsoft.VisualBasic.dll'
    'Microsoft.Win32.Registry.dll'
    'System.AppContext.dll'
    'System.ComponentModel.Annotations.dll'
    'System.ComponentModel.DataAnnotations.dll'
    'System.ComponentModel.EventBasedAsync.dll'
    'System.Configuration.dll'
    'System.Data.DataSetExtensions.dll'
    'System.Data.dll'
    'System.Diagnostics.Contracts.dll'
    'System.Diagnostics.TextWriterTraceListener.dll'
    'System.Drawing.dll'
    'System.Dynamic.Runtime.dll'
    'System.Formats.Tar.dll'
    'System.Globalization.Calendars.dll'
    'System.Globalization.Extensions.dll'
    'System.Globalization.dll'
    'System.IO.Compression.FileSystem.dll'
    'System.IO.Compression.ZipFile.dll'
    'System.IO.FileSystem.AccessControl.dll'
    'System.IO.FileSystem.DriveInfo.dll'
    'System.IO.FileSystem.Primitives.dll'
    'System.IO.IsolatedStorage.dll'
    'System.IO.Pipes.AccessControl.dll'
    'System.IO.UnmanagedMemoryStream.dll'
    'System.IO.dll'
    'System.Linq.AsyncEnumerable.dll'
    'System.Linq.Parallel.dll'
    'System.Linq.Queryable.dll'
    'System.Net.Http.Json.dll'
    'System.Net.HttpListener.dll'
    'System.Net.Mail.dll'
    'System.Net.Ping.dll'
    'System.Net.ServerSentEvents.dll'
    'System.Net.ServicePoint.dll'
    'System.Net.WebClient.dll'
    'System.Net.WebProxy.dll'
    'System.Net.WebSockets.Client.dll'
    'System.Net.WebSockets.dll'
    'System.Net.dll'
    'System.Numerics.dll'
    'System.Private.DataContractSerialization.dll'
    'System.Reflection.DispatchProxy.dll'
    'System.Reflection.Extensions.dll'
    'System.Reflection.TypeExtensions.dll'
    'System.Reflection.dll'
    'System.Resources.Reader.dll'
    'System.Runtime.CompilerServices.VisualC.dll'
    'System.Runtime.Handles.dll'
    'System.Runtime.InteropServices.JavaScript.dll'
    'System.Runtime.Serialization.Json.dll'
    'System.Runtime.Serialization.Xml.dll'
    'System.Runtime.Serialization.dll'
    'System.Security.AccessControl.dll'
    'System.Security.Cryptography.Cng.dll'
    'System.Security.Cryptography.Csp.dll'
    'System.Security.Cryptography.Encoding.dll'
    'System.Security.Cryptography.OpenSsl.dll'
    'System.Security.Cryptography.X509Certificates.dll'
    'System.Security.Principal.Windows.dll'
    'System.Security.Principal.dll'
    'System.Security.SecureString.dll'
    'System.Security.dll'
    'System.ServiceModel.Web.dll'
    'System.ServiceProcess.dll'
    'System.Text.Encoding.CodePages.dll'
    'System.Text.Encoding.dll'
    'System.Threading.AccessControl.dll'
    'System.Threading.Overlapped.dll'
    'System.Threading.Tasks.Dataflow.dll'
    'System.Threading.Tasks.Extensions.dll'
    'System.Transactions.dll'
    'System.ValueTuple.dll'
    'System.Web.HttpUtility.dll'
    'System.Web.dll'
    'System.Windows.dll'
    'System.Xml.Linq.dll'
    'System.Xml.Serialization.dll'
    'System.Xml.XPath.XDocument.dll'
    'System.Xml.XPath.dll'
    'System.Xml.XmlDocument.dll'
    'System.Xml.dll'
    'WindowsBase.dll'
)

$script:RequiredDotnetFrameworkFiles = @(
    'System.dll'
    'System.ComponentModel.TypeConverter.dll'
    'System.Core.dll'
    'System.Data.Common.dll'
    'System.Drawing.Primitives.dll'
    'System.Diagnostics.Process.dll'
    'System.IO.FileSystem.Watcher.dll'
    'System.IO.Pipes.dll'
    # JIT compilation of HttpConnectionPool's ordinary send path resolves Quic.
    'System.Net.Quic.dll'
    'System.Net.Requests.dll'
    'System.Private.CoreLib.dll'
    'System.Private.Xml.dll'
    'System.Private.Xml.Linq.dll'
    'System.Runtime.dll'
    'System.Runtime.Serialization.Formatters.dll'
    'System.Runtime.Serialization.Primitives.dll'
    'System.Transactions.Local.dll'
    'System.Xml.ReaderWriter.dll'
    'System.Xml.XDocument.dll'
    'System.Xml.XmlSerializer.dll'
    'mscorlib.dll'
    'netstandard.dll'
)

function Remove-UnusedDotnetFrameworkFiles {
    param([Parameter(Mandatory)][string]$FrameworkRoot)
    foreach ($file in $script:UnusedDotnetFrameworkFiles) {
        $path = Join-Path $FrameworkRoot $file
        if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
    }
}

function Assert-DotnetFrameworkFiles {
    param([Parameter(Mandatory)][string]$FrameworkRoot)
    $actual = @(Get-ChildItem -LiteralPath $FrameworkRoot -File -Filter '*.dll' -ErrorAction Stop |
        ForEach-Object Name)
    foreach ($file in $script:RequiredDotnetFrameworkFiles) {
        if ($file -cnotin $actual) { throw "Missing required framework file: $file" }
    }
    foreach ($file in $script:UnusedDotnetFrameworkFiles) {
        if ($file -cin $actual) { throw "Unused framework file still staged: $file" }
    }
}
