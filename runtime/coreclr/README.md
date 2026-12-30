# Android ARM64 CoreCLR

The source base is [dotnet/runtime v11.0.1](https://github.com/dotnet/runtime/commit/ee358105ac01d75539f3b08a5afd8230664af4ff).
[toolchain.lock.json](../../eng/toolchain.lock.json) pins that checkout and the
reviewed prebuilt ZIP separately. The mirrored ZIP retains its original
`packSourceRevision` in runtime-provenance.json. A fresh build records the
upstream base and uses the patches tracked by this toolchain commit.

[series](patches/series) specifies application order.

1. [Android crypto class loader](https://github.com/dotnet/runtime/commit/b85b9fbd264f0f25ab17f722162813ff7d0a1ea5)
   exposes `AndroidCryptoNative_InitWithClassLoader` so the host can resolve
   crypto helpers from the embedded DEX. Includes the upstream host tests.
2. [Diagnostic prefix mapping](https://github.com/dotnet/runtime/commit/d5fc836352132463dc0d7187baa032eaf71c7aa0)
   remaps native compiler diagnostic paths. Only the CMake change is included.

From the repository root, run `runtime/coreclr/build-coreclr.sh --plan` for
offline series validation and the build command. `--check-patches` fetches a
temporary shallow sparse checkout and runs `git apply --check` then `git apply`
for each patch. The checkout is removed on exit.

Both `--check-patches` and a full build first run [check-abi.sh](check-abi.sh).
It stops when the JIT-EE GUID of the checkout is not the one supported by
MonoMod's JIT hook, or when the runtime would ignore the locked ReadyToRun images.

## Changing the runtime version

1. Set `coreclr.version` and `upstreamCommit` in the lock to a release tag's commit.
2. Set `readyToRun.version` to the same version, with the SHA-256 of the
   `microsoft.netcore.app.crossgen2.<host>` and
   `microsoft.netcore.app.runtime.android-arm64` packages on nuget.org.
   `imageMajorVersion` is `READYTORUN_MAJOR_VERSION` in that tag's `readytorun.h`.
3. If the JIT-EE GUID changed, update `DetourRuntimeNET110Platform.cs`, the slot
   counts in `jit-info-layout.h` and the structures in `jit-info-allocation.c` from
   the new `corinfo.h` and `corjit.h`.
4. Compare the framework trim list in `AndroidPayload.ps1` with the new assemblies.
5. Run **Rebuild CoreCLR** on the branch, publish the reviewed ZIP and set
   `packUrl`, `packSha256` and `packSourceRevision`.

With no arguments the script performs a full Linux build using the same
sequence, then runs [package-coreclr.sh](package-coreclr.sh) on the finished checkout. Use the [manual workflow](../../.github/workflows/build-coreclr.yml)
for prerequisites. The script normalizes the shipping runtime NuGet package,
compiles the Android crypto JAR with D8, checks AArch64 ELF loads for at least
16 KiB alignment, verifies the class-loader export, and writes the ZIP,
standalone DEX and checksums to `artifacts/coreclr/`. Review the artifacts
before updating any published pack or lock.
