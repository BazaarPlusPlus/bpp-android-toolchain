# Android ARM64 CoreCLR

The source base is [dotnet/runtime at 12e2dc84c3fec81acb741410c787f23d8c65e32d](https://github.com/dotnet/runtime/commit/12e2dc84c3fec81acb741410c787f23d8c65e32d).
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

With no arguments the script performs a full Linux build using the same
sequence. Use the [manual workflow](../../.github/workflows/build-coreclr.yml)
for prerequisites. The script normalizes the shipping runtime NuGet package,
compiles the Android crypto JAR with D8, checks AArch64 ELF loads for at least
16 KiB alignment, verifies the class-loader export, and writes the ZIP,
standalone DEX and checksums to `artifacts/coreclr/`. Review the artifacts
before updating any published pack or lock.
