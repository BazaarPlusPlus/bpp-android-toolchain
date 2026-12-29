using AsmResolver.DotNet;
using AsmResolver.DotNet.Signatures;
using AsmResolver.PE.DotNet.Metadata.Tables;
using Il2CppInterop.Generator;
using Il2CppInterop.Generator.Runners;

internal static class DeterministicOutputTests
{
    public static void Run()
    {
        var root = Directory.CreateTempSubdirectory("interop-determinism-");
        try
        {
            var first = Generate(root.CreateSubdirectory("first"), "Original");
            var second = Generate(root.CreateSubdirectory("second"), "Original");
            foreach (var name in new[] { "Game.dll", "Il2Cppmscorlib.dll" })
            {
                if (!first[name].SequenceEqual(second[name]))
                    throw new Exception($"Identical inputs produced different bytes for {name}.");
            }

            var changed = Generate(root.CreateSubdirectory("changed"), "Changed");
            var original = ModuleDefinition.FromBytes(first["Game.dll"]);
            if (original.TimeDateStamp != DateTime.UnixEpoch || original.Mvid == Guid.Empty ||
                original.Mvid == ModuleDefinition.FromBytes(changed["Game.dll"]).Mvid)
                throw new Exception("Expected a fixed PE timestamp and a content-dependent MVID.");
        }
        finally { root.Delete(true); }
    }

    private static Dictionary<string, byte[]> Generate(DirectoryInfo output, string typeName)
    {
        var core = new AssemblyDefinition("mscorlib", new Version(4, 0, 0, 0));
        var module = new ModuleDefinition("mscorlib.dll");
        core.Modules.Add(module);
        TypeDefinition Add(string name, TypeDefinition? parent = null)
        {
            var type = new TypeDefinition("System", name, TypeAttributes.Public, parent);
            module.TopLevelTypes.Add(type);
            return type;
        }

        // The conversion and awaiter passes require primitive fields and delegate operators.
        var obj = Add("Object");
        var valueType = Add("ValueType", obj);
        Add("String", obj);
        var f = module.CorLibTypeFactory;
        foreach (var primitive in new[] { f.SByte, f.Byte, f.Int16, f.UInt16, f.Int32, f.UInt32,
                     f.Int64, f.UInt64, f.Single, f.Double, f.Char, f.Boolean })
            Add(primitive.Name!, valueType).Fields.Add(new FieldDefinition("m_value", FieldAttributes.Public, primitive));

        var del = Add("Delegate", obj);
        var sig = del.ToTypeSignature();
        foreach (var name in new[] { "Combine", "Remove" })
            del.Methods.Add(new MethodDefinition(name, MethodAttributes.Public | MethodAttributes.Static,
                MethodSignature.CreateStatic(sig, sig, sig)) { ImplAttributes = MethodImplAttributes.Runtime });
        var action = Add("Action", Add("MulticastDelegate", del));
        action.Methods.Add(new MethodDefinition("Invoke", MethodAttributes.Public | MethodAttributes.Virtual,
            MethodSignature.CreateInstance(f.Void)) { ImplAttributes = MethodImplAttributes.Runtime });

        var game = new AssemblyDefinition("Game", new Version(1, 0, 0, 0));
        var gameModule = new ModuleDefinition("Game.dll");
        game.Modules.Add(gameModule);
        gameModule.TopLevelTypes.Add(new TypeDefinition("Fixture", typeName, TypeAttributes.Public,
            gameModule.DefaultImporter.ImportType(obj)));
        Il2CppInteropGenerator.Create(new GeneratorOptions
        {
            Source = [core, game], OutputDir = output.FullName, NoXrefCache = true
        }).AddInteropAssemblyGenerator().Run();
        return output.GetFiles("*.dll").ToDictionary(file => file.Name, file => File.ReadAllBytes(file.FullName));
    }
}
