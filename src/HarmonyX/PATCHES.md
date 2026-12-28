# Android CoreCLR patch set

This branch extends upstream commit
`97b2a2e9cecd6d0c757da4dbb696abaff9163faa` with runtime-neutral fixes used
by Android CoreCLR hosts.

## Runtime emit compatibility

.NET 9 and later use the internal `RuntimeLocalBuilder` implementation and may
surface dynamic value types that cannot be resolved through an assembly file.
Harmony resolves the concrete local-builder type from the defining runtime
assembly before using the ambient type resolver. Android CoreCLR does not always
resolve the unqualified internal name through `Type.GetType`. Harmony also emits
compatible delegate types without disabling patching.

## Resolver precedence

Harmony's resolver event permits an earlier handler to select a custom
`MethodPatcher`. The default managed and native resolvers now preserve that
selection instead of overwriting it. This removes the need for downstream
post-build IL modification.

Build `Harmony/Harmony.csproj` for `netstandard2.0` and run the resolver and
CoreCLR probes before updating consumers.

## Concurrent delegate creation

Delegate IDs are assigned atomically and captured per request before either
emission path uses them. Reading the shared counter after waiting for the emit
lock could previously give two threads the same type name. Method-based cache
lookup and insertion now share a lock as well.

```powershell
dotnet test tests/DelegateFactory/DelegateFactory.Tests.csproj -c Release
```

This focused project references the real Harmony assembly and shared NUnit
regressions for unique emitted names and concurrent MethodInfo cache requests.
The cache test also preserves distinct calling-convention entries.
