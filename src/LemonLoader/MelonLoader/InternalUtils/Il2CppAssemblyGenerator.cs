using System.IO;
using MelonLoader.Utils;

namespace MelonLoader.InternalUtils
{
    internal static class Il2CppAssemblyGenerator
    {
        internal static bool Run()
        {
            if (MelonEnvironment.IsMonoRuntime)
                return true;

            if (!Directory.Exists(MelonEnvironment.Il2CppAssembliesDirectory))
            {
                MelonLogger.Error("Pre-generated Android Il2Cpp assemblies were not found.");
                return false;
            }

            string[] interopAssemblies = Directory.GetFiles(
                MelonEnvironment.Il2CppAssembliesDirectory,
                "*.dll",
                SearchOption.TopDirectoryOnly);
            if (interopAssemblies.Length == 0)
            {
                MelonLogger.Error("The Android Il2Cpp assembly directory is empty.");
                return false;
            }

            MelonLogger.MsgDirect($"Using {interopAssemblies.Length} pre-generated Android Il2Cpp assemblies.");
            return true;
        }
    }
}
