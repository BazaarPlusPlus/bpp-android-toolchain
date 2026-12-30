# BPP Android toolchain

Builds the game-independent Android ARM64 Loader and the Linux x64 Patcher CLI.
Both products read the repository's [VERSION](VERSION). For a version such as
`1.0.0`, managed assemblies use `1.0.0.0` and the CLI reports
`1.0.0+<git commit>`. The embedded CoreCLR has its own upstream version.

## Build and test

Use a clean checkout with Git, just, Bash, jq, tar, Python 3, PowerShell 7.3+, git-cliff,
the SDK in [global.json](src/LemonLoader/global.json) and the .NET 8 runtime.
Install the JDK, SDK platform, build tools, NDK and CMake versions in
[toolchain.lock.json](eng/toolchain.lock.json). Set `JAVA_HOME`,
`ANDROID_SDK_ROOT` and `ANDROID_NDK_ROOT` to those installations.

```sh
just test
just build-loader
just build-patcher
just emit-manifest
```

Use `just test-loader` or `just test-patcher` to run one suite.
Linux runs the ELF host fixtures and both host detour probes. Apple Silicon skips the probes because macOS denies changes to executable page permissions. On macOS the managed, JVM, DEX and
packaging checks run locally. Running the packaged Patcher requires Linux x64.
Loader downloads the pinned CoreCLR ZIP and checks SHA-256 before extraction. A Release
build also downloads the pinned ReadyToRun compiler and startup profile from nuget.org.

## Repository layout

| Path | Contents |
| --- | --- |
| [src/LemonLoader](src/LemonLoader) | Android bootstrap, managed Loader, staging and package verification |
| [src/LemonLoader.Patcher](src/LemonLoader.Patcher) | Patcher Core, CLI and packaging |
| [src](src) | Vendored Dobby, HarmonyX, Il2CppInterop, Java.Interop and MonoMod sources |
| [eng/provenance.lock.json](eng/provenance.lock.json) | Upstream origins, source trees, licenses, pruning and package identities |
| [runtime/coreclr](runtime/coreclr) | Pinned upstream build and ordered Android patches |

Run `just check-coreclr-patches` to check the series against upstream without
compiling CoreCLR. The manual **Rebuild CoreCLR** workflow uploads a candidate
pack for review. It never updates the published runtime.

## Releases

CI runs on Ubuntu for pull requests, pushes to main and manual runs. The release
workflow accepts a pushed or manually selected tag matching `v<VERSION>` and
reuses CI. Only the publish job can write a release. The five release files
also appear locally in `artifacts/` after the build commands above.

- `toolchain-manifest.json`
- `bpp-android-loader-arm64.zip` and `.sha256`
- `bpp-android-patcher-linux-x64.tar.gz` and `.sha256`

[emit-manifest.ps1](eng/emit-manifest.ps1) checks both sidecars and internal
release identities, then records the tag, commit, CoreCLR pins, artifact names,
sizes and hashes. The Loader ZIP keeps its assets, native library, legal files
and release metadata at their Android installation paths. Extract the Patcher
tarball with its bundled `Tools/Il2CppInterop` directory beside the executable.

See [third-party notices](THIRD-PARTY-NOTICES.md) for licensing.
