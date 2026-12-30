set shell := ["bash", "-euo", "pipefail", "-c"]

test: test-loader test-patcher
    pwsh -File eng/test-version.ps1
    pwsh -File eng/test-manifest.ps1
    bash runtime/coreclr/test-series.sh
    bash runtime/coreclr/test-abi.sh
    bash runtime/coreclr/test-package.sh

test-loader:
    cd src/LemonLoader && pwsh -File scripts/setup-android-dependencies.ps1
    cd src/LemonLoader && pwsh -File scripts/test/test-scripts.ps1
    cd src/LemonLoader && pwsh -File scripts/test/test-source-dependencies.ps1
    cd src/LemonLoader && bash scripts/test-release-notes.sh
    bash src/LemonLoader/scripts/test/test-runtime-native-paths.sh
    cd src/LemonLoader && pwsh -File scripts/test/test-android-callbacks.ps1
    if [[ $(uname) == Linux ]]; then cd src/LemonLoader && for suite in bootstrap logging deployment; do bash scripts/test/test-android-$suite.sh; done; fi
    cd src/LemonLoader && dotnet run --project tests/Android/Managed
    cd src/LemonLoader && dotnet run --project tests/Android/GameInformation -c Release
    dotnet run --project src/Il2CppInterop/Il2CppInterop.Runtime.Tests -c Release
    cd src/LemonLoader && jvm=libjvm.so; if [[ $(uname) == Darwin ]]; then jvm=libjvm.dylib; fi; dotnet run --project tests/Android/JniHost/JniHost.csproj -c Release -- java-interop "$JAVA_HOME/lib/server/$jvm"

test-patcher:
    cd src/LemonLoader.Patcher && TMPDIR="$(cd "${TMPDIR:-/tmp}" && pwd -P)" pwsh -File scripts/test.ps1 -Configuration Release
    DOTNET_ROLL_FORWARD=Major dotnet run --project src/Il2CppInterop/Il2CppInterop.Generator.Tests -c Release -p:GeneratePackageOnBuild=false
    bash src/LemonLoader.Patcher/scripts/test-release-notes.sh

build-loader:
    cd src/LemonLoader && pwsh -File scripts/setup-runtime.ps1 -Pack
    cd src/LemonLoader && pwsh -File scripts/build.ps1 -Configuration Release
    mkdir -p artifacts
    cp src/LemonLoader/Output/Releases/bpp-android-loader-arm64.zip{,.sha256} artifacts/

build-patcher:
    cd src/LemonLoader.Patcher && pwsh -File scripts/publish.ps1
    cd src/LemonLoader.Patcher && pwsh -File scripts/package-release.ps1
    mkdir -p artifacts
    cp src/LemonLoader.Patcher/Output/Packages/v$(cat VERSION)/bpp-android-patcher-linux-x64.tar.gz{,.sha256} artifacts/

check-coreclr-patches:
    bash runtime/coreclr/test-series.sh
    bash runtime/coreclr/test-abi.sh
    bash runtime/coreclr/test-package.sh
    bash runtime/coreclr/build-coreclr.sh --check-patches

emit-manifest:
    pwsh -File eng/emit-manifest.ps1
