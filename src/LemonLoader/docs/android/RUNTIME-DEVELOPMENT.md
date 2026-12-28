# Runtime source development

Run these commands from the LemonLoader repository root. Normal product builds
consume validated runtime packs; rebuilding CoreCLR is an explicit maintainer
workflow. Runtime hosting and crypto behavior are in [RUNTIME.md](RUNTIME.md).
Build/packaging, Bionic startup and crypto investigation findings are in
[runtime troubleshooting](RUNTIME-TROUBLESHOOTING.md).

## Source selection

`eng/runtime-profiles.json` owns the runtime repository URL, version and exact
revision. Android and Bionic share one reviewed source revision. The source is
archived in `BazaarPlusPlus/dotnet-runtime-android` as a single new root commit,
recorded as `archiveRevision`. Setup checks out that commit; checkouts of either
revision are accepted, and both build and stamp as `revision`. CoreCLR 10
recovery is retired; product setup resolves only the maintained profiles.

```powershell
pwsh -NoProfile -File scripts/setup-runtime.ps1
pwsh -NoProfile -File scripts/build-runtime.ps1 -Plan
pwsh -NoProfile -File scripts/build-runtime.ps1 -RuntimeProfile all
```

Setup selects `../dotnet-runtime` only when HEAD matches either revision;
otherwise it creates `.dependencies/dotnet-runtime/<archiveRevision>`. Existing sources
are checked without fetching, switching branches or changing local work. A new
cache is detached at the archive commit. Runtime setup checks tracked changes,
as the builder does; untracked artifacts links, lock files and local inputs are
preserved. Vendored dependencies use a stricter untracked-file check.
Missing unpublished revisions
must be made available by the maintainer; setup never substitutes upstream/main.
For an external checkout, pass `-SourceRoot <checkout>` to setup and build.

## Toolchain and outputs

The builder uses PowerShell 7 on Linux x64, or WSL on Windows (default distribution
Ubuntu-24.04), with prerequisites from the selected dotnet/runtime source. On WSL,
source and output must be on the same non-C Windows drive. Output must always be
outside source. This preserves the Windows sibling layout and prevents recursion.
Use `-Distribution` and `-OutputRoot` to override the defaults.

WSL defaults reuse these user caches; environment variables may override them:

| Input | Environment variable | Default under WSL home |
| --- | --- | --- |
| Linux Android NDK r27d | ANDROID_NDK_ROOT | .cache/lemonloader/android-ndk-r27d |
| Android SDK | ANDROID_SDK_ROOT | .cache/lemonloader/android-sdk |
| JDK 21 | JAVA_HOME | .cache/lemonloader/jdk-21.0.12.1-1 |
| Bionic OpenSSL headers | OPENSSL_INCLUDE_DIR | .cache/lemonloader/openssl-build-headers/extracted/usr/include |

Install the exact SDK requested by the runtime checkout's own global.json; it is
distinct from Loader's product SDK. If dotnet-install's ordinary preview feed
does not contain that exact build, use Microsoft's official dotnet CI feed rather
than downgrading the SDK/compiler. Runtime NuGet.config is passed explicitly to
restore so external artifacts do not change feed discovery.

One source checkout has an exclusive build lock. Its artifacts symlink selects
separate `Output/RuntimeDevelopment/<revision>/<rid>/artifacts` trees. Builds run
sequentially. Bionic alone disables FeatureXplatEventSource and supplies OpenSSL
headers; common options stay identical. Source status/diff, command, log, exit
code and package checksums remain beside each target's outputs, outside releases.
Git for Windows is used through WSL interop when available to avoid expensive
Linux Git stat scans on DrvFS; otherwise Linux Git is used.
The verified checkout HEAD is passed explicitly as SourceRevisionId, including in
development mode, so native version identity does not depend on Linux Git reading
Windows worktree metadata.

An existing non-link source artifacts directory is rejected. Preserve it manually
outside the checkout before building; do not overwrite it or recursively clean
through the artifacts link. When moving a checkout, preserve the link target and
pass the old OutputRoot explicitly if continuing those outputs.

## Local changes

```powershell
pwsh -NoProfile -File scripts/build-runtime.ps1 -RuntimeProfile android `
    -SourceRoot "<edited-checkout>" -Development
```

Locked builds require the configured revision and no tracked edits. Development
allows another HEAD and tracked edits, recording outputs under
`Output/RuntimeDevelopment/local/<actual-commit>/<rid>`. Plan checks paths and
revision without creating outputs or changing artifacts; build also checks the
working tree. Explicit SourceRoot is necessary when a sibling no longer matches
the pin. Build never fetches or changes branches.

## Prepare and package

Use the matching Shipping runtime nupkg and its recorded SHA-256:

```powershell
pwsh -NoProfile -File scripts/build/prepare-runtime-pack.ps1 `
    -RuntimeProfile android -Nupkg "<runtime-pack.nupkg>" `
    -ExpectedSha256 "<sha256>" -RuntimeSourceRoot "<checkout>"
pwsh -NoProfile -File scripts/build/package-runtime.ps1 -RuntimeProfile all
```

Bionic preparation requires OpenSslRoot (Android ARM64 shared libraries) and
OpenSslLicense. Android compiles the matching helper DEX from source;
LinuxAndroidSdkRoot and LinuxJavaHome override its Linux/WSL tools. ZIP safety, source
revision, nupkg hash, pack inventory, AArch64 symbols and 16 KiB LOAD alignment
remain checked. Use a new Destination for changed inputs; existing packs are not
overwritten. Pack hashes detect content mismatch, not source authenticity.

Use `-Development` throughout prepare/import/package and product build for local
source packs. Import places them under Output/RuntimePacks/local, packaging under
Output/DevelopmentRuntimeArtifacts, and Loader builds under
Output/DevelopmentReleases. Pass the pack explicitly to product build with
CoreClrRuntimePackRoot. Development never relaxes ABI, RID, crypto or file-content
validation, and formal staging rejects development packs.

## Validation and publication

Runtime archives contain runtime inputs, provenance, licenses and pack inventory.
Loader active Release/APK layout 9 uses minimal payload configuration and embeds
Android crypto DEX in libmain.so; it does not ship installed identity/digest
inventories. Historical layout 8 and external DEX inputs are unsupported.
See [ARTIFACTS.md](ARTIFACTS.md) and [DEPLOYMENT.md](DEPLOYMENT.md).

```powershell
pwsh -NoProfile -File scripts/test/test-source-dependencies.ps1
pwsh -NoProfile -File scripts/test/test-runtime-profiles.ps1
pwsh -NoProfile -File scripts/test/test-runtime-source-build.ps1
```

For a real imported pack, the existing profile test validates it, packages it
twice in an isolated Output/Tests directory, checks its SHA-256 sidecar and
validates the unpacked archive. It does not replace retained release outputs:

```powershell
pwsh -NoProfile -File scripts/test/test-runtime-profiles.ps1 `
    -RuntimeProfile android -RuntimePackRoot "<validated-pack>"
```

Run separately for Bionic; add -Development for an explicitly selected local pack.

Host/source fixtures verify orchestration and contracts, not ART or real TLS.
Use the [device procedure](../maintenance/embedded-crypto-acceptance.md) for crypto,
handler coexistence, application lifecycle and exact-build symbol matching.
OpenSSL source/security review, additional games/devices and physical 16 KiB pages
remain independent release gates. Preserve source changes in reviewed forks;
never rewrite a built SO or substitute old crypto shims.

Publish the reviewed runtime revision and archives before a consuming Loader tag.
The runtime tag is coreclr-<version>-<first-12-revision-chars>, with Android/Bionic
assets and SHA-256 sidecars. Loader CI consumes those exact assets. Do not publish
development packs or relabel them as formal builds. Upstream updates require
reviewing one revision, updating both active pins, rebuilding/preparing both
targets and repeating acceptance. Do not reapply legacy fixes already upstream.

### CI builds

The runtime fork's `Embedded runtime packs` workflow uses a full LemonLoader commit
as `tooling_revision`. It reads both runtime pins from that commit and checks out
the exact runtime source, rather than implicitly upgrading to runtime/main.
The workflow reuses these build, prepare, validation and deterministic packaging
scripts on Ubuntu 24.04. Each RID has its own runner and source checkout.

Java/Android helper tools retain their archive hashes; NDK r27d is selected by SDK
revision. Bionic OpenSSL is source-built by `build-runtime-openssl.sh` from the
checksum-pinned 3.5.9 LTS release, with API 26 and 16 KiB alignment. Its source/security
qualification is not replaced by the build migration. Native source and build
prefixes map to stable diagnostic paths during compilation. OpenSSL compiles
relative source filenames and uses a fixed installation prefix with DESTDIR staging;
its version banner must not capture a private installation or prefix-map argument.
The native inspection gate rejects build paths in every final shared library,
including the separately built OpenSSL inputs.

The source archive has no workflows, so this needs a repository that carries
`embedded-runtime.yml`:

```powershell
gh workflow run embedded-runtime.yml --repo <runtime-build-repository> `
    -f tooling_revision=<full-reviewed-loader-commit> -F publish=false
```

Build-only runs retain the two archives and checksum sidecars as workflow artifacts.
`publish=true` creates a new runtime release only after both profiles and package
checks pass; an existing release is never updated or overwritten. No personal
token or local binary upload is needed. Loader consumes the new exact release
using its existing download/validation path. Device qualification remains separate.

### Release metadata

Use `CoreCLR <version> (<first-12-source-revision-chars>)` as the title for every
runtime release, including historical releases with older tag names. The revision
identifies the pack's runtime source, which can differ from a packaging tag's target.
Keep the following body structure; fill it from the actual published inputs:

```markdown
Runtime packs for embedding CoreCLR in LemonLoader.

## Source

- Runtime: .NET <version>
- Revision: `<full-source-revision>`

## Changes

<Changes relative to the preceding release, or the initial pack's scope.>

## Packages

| Archive | Crypto backend |
| --- | --- |
| `dotnet-runtime-<version>-<rid>.zip` | <backend> |

<Archive contents and available SHA-256 verification.>

## Compatibility

<Architecture, minimum Android API, host requirements and relevant limitations.>
```

Describe each release's own requirements; do not rewrite historical support to
match today's Loader. Keep titles independent of the GitHub prerelease flag and
state upstream preview limitations in compatibility text when applicable.
Correct prose without rebuilding:

```powershell
gh release edit "<tag>" --repo BazaarPlusPlus/dotnet-runtime-android `
    --title "<title>" --notes-file "<notes.md>"
```

Preserve published tags, assets, prerelease status and Latest selection during
metadata-only corrections. Keep temporary notes and release snapshots in ignored
Output; this guide owns the format.
