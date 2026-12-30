$ErrorActionPreference = 'Stop'
$fixture = [IO.Directory]::CreateTempSubdirectory().FullName
try {
    foreach ($product in 'LemonLoader','LemonLoader.Patcher') {
        $dir = "$fixture/src/$product"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item "$PSScriptRoot/../src/$product/Directory.Build.props" $dir
        '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>' |
            Set-Content "$dir/Version.csproj"
        foreach ($value in '4.12.7','2.8.31') {
            $value | Set-Content "$fixture/VERSION"
            $props = & dotnet msbuild "$dir/Version.csproj" -getProperty:Version,AssemblyVersion
            if ($LASTEXITCODE) { throw "Could not evaluate $product." }
            $actual = ($props -join "`n" | ConvertFrom-Json).Properties
            if ($actual.Version -cne $value -or $actual.AssemblyVersion -cne "$value.0") {
                throw "$product ignored VERSION."
            }
        }
        Remove-Item "$fixture/VERSION"
        & dotnet msbuild "$dir/Version.csproj" -getProperty:Version 2>&1 | Out-Null
        if (!$LASTEXITCODE) { throw "$product accepted a missing VERSION." }
    }
    $global:LASTEXITCODE = 0
    Write-Host 'PASS both products follow VERSION and reject a missing file'
} finally { Remove-Item -Recurse -Force -LiteralPath $fixture }
