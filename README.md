# bpp-android-toolchain

Source for the Android mod-loader toolchain used by BazaarPlusPlus: the
LemonLoader Android port and the libraries it is built from, pinned in one place.

> **Status:** source import only. The components are unmodified snapshots, apart
> from the pruning listed below. The build scripts in `src/LemonLoader` still
> expect each dependency as a separate Git checkout and do not yet build from
> this layout.

## Layout

| Path | Contents | License |
|---|---|---|
| `src/LemonLoader/` | Loader, Android bootstrap (`libmain.so`), build scripts | Apache-2.0 |
| `src/Dobby/` | Native inline hooking | Apache-2.0 |
| `src/Il2CppInterop/` | IL2CPP and managed interop | LGPL-3.0-only |
| `src/MonoMod/` | Runtime detours; includes `MonoMod.Common/` | MIT |
| `src/HarmonyX/` | Managed patching | MIT |
| `src/Java.Interop/` | JNI bindings, from `dotnet/android` | MIT |
| `vendor/nupkgs/` | Mirrored `Il2CppInterop.*` 1.5.1-ci.845 packages | LGPL-3.0-only |
| `eng/components.lock.json` | Commits, tree hashes, licenses, pruned files, package hashes | |

The .NET 11 CoreCLR source is archived separately in
[`dotnet-runtime-android`](https://github.com/BazaarPlusPlus/dotnet-runtime-android).

## Provenance

Components are imported as snapshots without their Git history.
`eng/components.lock.json` records where each one came from. The pinned commits
are the LemonLoader Android port's downstream revisions, not upstream releases.

A component marked `"verbatim": true` has the same Git tree hash as the original
commit, which you can check directly:

```sh
git rev-parse HEAD:src/Dobby   # equals originalTree in the lockfile
```

Files left out of the import:

- **LemonLoader:** the bundled desktop .NET 6 archives
  (`Dependencies/Dotnet6/*.zip`), the desktop Mono class libraries (`BaseLibs/`),
  and `Dependencies/SupportModules/Mono/Libs/UnityEngine.dll`. Desktop and Mono
  targets do not build from this tree.
- **MonoMod:** `MonoMod.UnitTest/lib/0Harmony.dll`.

There is deliberately no `Directory.Build.props` or `NuGet.config` at the root,
because MSBuild and NuGet would apply them to every component.

This repository contains no game files, and none may be added.

## License

Each component keeps its own license; see
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). The root [LICENSE](LICENSE)
(Apache-2.0) covers only the tooling and documentation outside `src/` and
`vendor/`.

This project is not affiliated with or endorsed by the upstream projects.
