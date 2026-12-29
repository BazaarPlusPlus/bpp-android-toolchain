using AsmResolver.DotNet;

namespace Il2CppInterop;

internal static class Utils
{
    public static List<AssemblyDefinition> LoadAssembliesFrom(DirectoryInfo directoryInfo)
    {
        return directoryInfo.EnumerateFiles("*.dll")
            .OrderBy(file => file.Name, StringComparer.Ordinal)
            .Select(file => AssemblyDefinition.FromFile(file.FullName))
            .ToList();
    }
}
