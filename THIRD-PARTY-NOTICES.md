# Third-party notices

The root `LICENSE` (Apache-2.0) covers only files outside `src/`.
Everything listed here keeps its own license, and the license files in each
component are authoritative. Exact revisions are in `eng/provenance.lock.json`.

## Components

| Component | Path | License | Copyright | License text |
|---|---|---|---|---|
| LemonLoader / MelonLoader | `src/LemonLoader` | Apache-2.0 | 2020-2022 Lava Gang; Android port 2026 Jitsu | [LICENSE.md](src/LemonLoader/LICENSE.md), [NOTICE.txt](src/LemonLoader/NOTICE.txt) |
| LemonLoader.Patcher v2.1.0 | `src/LemonLoader.Patcher` | Apache-2.0 | 2026 Jitsu | [LICENSE](src/LemonLoader.Patcher/LICENSE), [NOTICE](src/LemonLoader.Patcher/NOTICE) |
| Dobby | `src/Dobby` | Apache-2.0 | Dobby authors (jmpews) | [LICENSE](src/Dobby/LICENSE) |
| Il2CppInterop | `src/Il2CppInterop` | LGPL-3.0-only | knah, BepInEx and contributors | [LICENSE](src/Il2CppInterop/LICENSE) |
| MonoMod | `src/MonoMod` | MIT | 2015-2020 0x0ade | [LICENSE](src/MonoMod/LICENSE) |
| MonoMod.Common | `src/MonoMod/MonoMod.Common` | MIT | 2019-2020 0x0ade | [LICENSE](src/MonoMod/MonoMod.Common/LICENSE) |
| HarmonyX | `src/HarmonyX` | MIT | 2020 BepInEx | [LICENSE](src/HarmonyX/LICENSE) |
| Harmony, in HarmonyX | `src/HarmonyX` | MIT | 2017 Andreas Pardeike | [LICENSE.Harmony](src/HarmonyX/LICENSE.Harmony) |
| Java.Interop | `src/Java.Interop` | MIT | .NET Foundation Contributors | [LICENSE](src/Java.Interop/LICENSE), [ThirdPartyNotices.txt](src/Java.Interop/ThirdPartyNotices.txt) |

## Code bundled inside components

| Code | Location | License |
|---|---|---|
| plthook (Kubo Takehiro) | `src/LemonLoader/MelonLoader.Bootstrap/Platforms/Android/Native/third_party/plthook` | BSD-2-Clause |
| SharpZipLib | `src/LemonLoader/MelonLoader/BackwardsCompatibility/ICSharpCode/SharpZipLib` | MIT |
| TinyJSON | `src/LemonLoader/MelonLoader/BackwardsCompatibility/TinyJSON` | MIT |
| Semver | `src/LemonLoader/MelonLoader/Semver` | MIT |
| TypeNameHelper (.NET Foundation) | `src/HarmonyX/Harmony/Tools/TypeNameHelper.cs` | Apache-2.0 |
| LLVM `clear_cache` | `src/Dobby/source/Backend/UserMode/ExecMemory/clear-cache-tool-all.c` | Apache-2.0 WITH LLVM-exception |

`src/LemonLoader/Dependencies/SupportModules/Il2Cpp/Libs` and
`src/Il2CppInterop/Il2CppInterop.Runtime/Libs` contain compile-time reference
assemblies inherited unchanged from upstream. They are interop proxies generated
by Il2CppInterop, not the original Unity or Mono assemblies.
