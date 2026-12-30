# Android CoreCLR runtime

Android LemonLoader uses one managed backend: ARM64 CoreCLR from .NET 11,
with Android JNI cryptography. Android managed Loader targets
`net10.0`; its runtimeconfig requests `LatestMajor` roll-forward into the private
runtime.

The maintained version and source revision are defined once in
`eng/toolchain.lock.json`. CoreCLR 10 recovery is retired.
Release manifests record the artifact identity
and hashes produced by that dependency, not a second set of hand-maintained
revision constants.

Android uses JNI crypto and retains official synchronous HTTP rejection.
Runtime packs are validated before staging.

## Hosting model

The NDK bootstrap follows the upstream Android CoreCLR embedding model:

1. find the extracted `Microsoft.NETCore.App` directory;
2. initialize Android JNI crypto;
3. load and verify `libcoreclr.so`;
4. build the trusted-platform-assembly and native search paths;
5. call `coreclr_initialize`;
6. create the `MelonLoader.NativeHost` delegate with
   `coreclr_create_delegate`;
7. keep the runtime alive until process exit.

The runtime is accepted only when it exports the CoreCLR host functions and does
not expose a MonoVM identity. There is no fallback backend.

## Precompiled code

The runtime pack contains IL only. Release staging compiles the Loader assemblies
and part of `System.Private.CoreLib.dll` with the crossgen2 released with the same
runtime version, so their methods start as ReadyToRun code and are compiled again
only when hot. CoreLib is limited to the methods in Microsoft's startup profile to
bound the download size. Other framework assemblies and Development builds stay IL.

The `readyToRun` entry of the toolchain lock pins the compiler, the profile and
the image version. The runtime does not report an image it cannot use; it compiles
those methods at run time instead. Staging therefore checks every image.
Harmony patches replace a precompiled method like any other, but a caller
in the same assembly may already contain an inlined copy.

## Private layout

```text
<application-data>/dotnet/
  shared/Microsoft.NETCore.App/<version>/
    System.Private.CoreLib.dll
    libcoreclr.so
    libclrjit.so
    ...
```

Native runtime files stay in application-owned storage. Android versions and
device policies do not consistently permit native execution from shared storage.

## Cryptography

Android CoreCLR uses `libSystem.Security.Cryptography.Native.Android.so` and Java
helper classes. The runtime artifact contains a deterministic helper DEX as a
verified build input. The active Android bootstrap embeds these bytes at compile
time and creates an `InMemoryDexClassLoader` on API 26+. No DEX file is extracted
or added to the application's top-level DEX entries.

The native shim exports `AndroidCryptoNative_InitWithClassLoader(JavaVM*, jobject)`.
The host calls it once, on an attached thread, before any crypto operation. Startup
is serialized by the host. Helper classes are resolved through the supplied
loader; platform classes still use JNI `FindClass`. The retained loader and ELF
byte storage have process lifetime. The host uses `dlopen`, not Java `System.load`,
and supplies the exact initialized module for every crypto P/Invoke.

This avoids a second namespace-local copy with missing JNI state. This path
applies to the Android profile only.

Historical Android Releases used the application ClassLoader and
top-level helper DEX. That input path is retired. Old
runtime packs without the explicit host export cannot build embedded Android
products: rebuild the runtime fork rather than substituting a legacy shim.

## Runtime source

See [runtime source development](RUNTIME-DEVELOPMENT.md) for the upstream base,
Android patches and manual Linux build.

The normal LemonLoader build consumes a versioned runtime artifact. A full
runtime source build is an explicit maintainer workflow and publishes the same
`managed/`, `native/`, and `runtime-provenance.json` interface consumed by the
loader build.

## Managed compatibility

The Android build uses source forks rather than rewriting restored DLLs:

- MonoMod.Common handles the .NET 10 DynamicMethod field and .NET 11 runtime
  method-handle changes.
- HarmonyX resolves the concrete runtime local-builder type and dynamic delegate
  types used by .NET 9 and later.
- HarmonyX default patcher resolvers preserve a patcher selected by an earlier
  resolver.

The build runs focused MonoMod and Harmony probes before staging these
assemblies. RuntimeDetour and Harmony patching remain enabled; unsupported
legacy JIT-specific behavior uses MonoMod's existing fallback.

## Identity and provenance

The source build output keeps full internal provenance, including the build
command and normalized content hash. Runtime publication creates a minimal
`runtime-provenance.json` containing only the version, source revision, backend,
hosting model, engine hash, runtime RID, crypto backend and development marker.
Import and archive packaging construct this public object explicitly; extra input
fields such as
build commands and private paths stay out of published packs. Staging validates
that identity but does not copy the provenance file into the APK.

Active layout-9 Releases record runtime version/source identity and RID in
`lemonloader-release.json`, whose file inventory verifies runtime bytes before
injection. They do not copy identity JSON into the APK. Layout-8 input support is
retired. Native startup checks
actual CoreCLR exports and crypto initialization rather than colocated digests.

## Failure handling

Initialization failures return an error to the Java caller. Inspect bootstrap
logcat and the runtime's error output; do not require legacy-only diagnostic
markers on the active profiles. A partially initialized CoreCLR
instance is not retried in the same process because native callbacks may already
have escaped.
