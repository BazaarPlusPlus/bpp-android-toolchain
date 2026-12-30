# Building Android LemonLoader

Unless a block says otherwise, run commands from the Loader directory
(`src/LemonLoader`) of a complete monorepo checkout.

## Requirements

| Input | Requirement |
| --- | --- |
| PowerShell | 7 or later |
| Product .NET SDK | Exact version in `global.json` (currently 10.0.204) |
| Android SDK | CMake 3.31.6 (`cmake;3.31.6`), which includes Ninja |
| Java tools | JDK 21.0.8 (`JAVA_HOME`); SDK build-tools 36.0.0 for embedded callbacks |
| Android NDK | r27d (`27.3.13750724`) |
| Target | Android API 26+, `arm64-v8a` |

Exact tool and dependency versions are defined in `eng/toolchain.lock.json`;
source commits and tree hashes in `eng/provenance.lock.json` at the monorepo root.
Scripts read those files; revision hashes are not duplicated in command defaults.
Runtime selection lives in
`eng/toolchain.lock.json`: product SDK, Android Loader TFM (`net10.0`) and embedded
runtime (.NET 11) are different inputs, not conflicting version requirements.

## Source dependencies

Dobby, Il2CppInterop, HarmonyX, MonoMod (with MonoMod.Common) and dotnet/android's
Java.Interop are vendored beside Loader in `src/`. Nothing is cloned. Check them
against the lockfile with:

```powershell
pwsh -NoProfile -File scripts/setup-android-dependencies.ps1
```

Builds run the same check for every component: its committed Git tree must equal
`importedTree` in the lockfile, and it must have no modified or untracked files.
Ignored build output is allowed. A change to vendored source, including one on a
pull request branch, therefore needs the new tree hash in the lockfile:

```powershell
git rev-parse HEAD:src/<component>
```

Loader assemblies use the toolchain commit. Vendored dependencies retain their upstream revision stamps.

`Il2CppInterop.*` 1.5.1-ci.845 packages restore from `vendor/nupkgs`; all other
packages come from nuget.org.

Use the corresponding `-DobbySourceRoot`, `-Il2CppInteropSourceRoot`,
`-HarmonyXSourceRoot`, `-MonoModSourceRoot` or `-JavaInteropSourceRoot` for a
separate checkout of the same source. For Java.Interop, pass the
`external/Java.Interop` directory of a dotnet/android checkout.
Managed builds compile the callback helper into an embedded DEX resource with
`ANDROID_SDK_ROOT` and `JAVA_HOME`. Compiler/build-tools versions come from
`eng/toolchain.lock.json`; different JDK vendors may use the same pinned
compiler version. The helper targets Java 8 bytecode and API 26. Each build uses
fresh staging and replaces the embedded DEX only after compilation succeeds;
old output classes never enter the DEX. It is not a separate
APK DEX entry and does not change CoreCLR crypto packaging.

## Runtime artifact

Active builds consume a local pack matching the selected runtime profile. They
do not automatically download a pack or fall back to .NET 10. Download the
published Android pack once, as CI does:

```powershell
pwsh -NoProfile -File scripts/setup-runtime.ps1 -Pack
```

This fetches the release asset pinned by URL and SHA-256 in
`eng/toolchain.lock.json`, validates it and installs it where builds look for
it. An existing valid pack is reused; `-PackRoot` selects another directory.

Runtime preparation, import, development packaging and source compilation belong
to [Runtime development](RUNTIME-DEVELOPMENT.md). They are separate from product
builds and retain development identity; packaging never qualifies a runtime.

Use `-CoreClrRuntimePackRoot <directory>` for a reviewed local/offline pack. A
runtime pack contains:

```text
managed/
native/
runtime-provenance.json
pack-files.json
LICENSE.TXT
THIRD-PARTY-NOTICES.TXT
```

## Release build

```powershell
$env:ANDROID_SDK_ROOT = "<android-sdk>"
$env:ANDROID_NDK_ROOT = "<android-ndk-r27d>"
$env:JAVA_HOME = "<jdk-21.0.8>"
pwsh -NoProfile -File scripts/setup-runtime.ps1 -Pack
pwsh -NoProfile -File scripts/build.ps1 -Configuration Release
```

The [script catalog](../../scripts/README.md#narrow-backends) lists native,
managed, staging and archive entries for a targeted rebuild.

The final files are:

```text
Output/Release/linux-bionic-arm64/package/
Output/Releases/bpp-android-loader-arm64.zip
Output/Releases/bpp-android-loader-arm64.zip.sha256
```

The historical staging directory uses the managed build RID. CoreCLR uses `android-arm64`.

For local dependency edits, pass `-Development` (alias `-AllowDirtyDependencies`)
to isolate packages under `Output/DevelopmentReleases`. It relaxes source selection, not content or ABI
validation; those outputs must not be uploaded as formal release assets.

The release is game-independent. Interop assemblies, Mods, configuration,
alignment, signing, and APK mutation belong to LemonLoader.Patcher.

## Validation

The build rejects incorrect dependency revisions, dirty dependency source,
non-AArch64 native files, glibc imports, ELF load alignment below `0x4000`,
missing JNI or host exports, ambiguous runtime identity, incomplete Android
cryptography files, and inconsistent hashes or manifests.

Changes shared with desktop builds must also pass:

```powershell
dotnet build MelonLoader.sln --configuration Release -p:Platform=x64
```

For a compile-only desktop check, omit the bootstrap's automatic NativeAOT
publish step:

```powershell
dotnet build MelonLoader.sln --configuration Release -p:Platform=x64 -p:SkipPublishAfterBuild=true
```

Use this narrower check when automatic publication fails with `Cross-OS native
compilation is not supported`. It validates desktop compilation, not a published
desktop bootstrap; report that limitation separately from Android verification.

Hosted CI should consume published dependency and runtime artifacts. Source
runtime builds remain a dedicated fork-maintenance workflow rather than part of
every product build.
