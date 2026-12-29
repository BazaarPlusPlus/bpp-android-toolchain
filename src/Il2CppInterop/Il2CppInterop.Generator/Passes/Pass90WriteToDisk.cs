using System.Runtime.Versioning;
using System.Security.Cryptography;
using AsmResolver;
using AsmResolver.DotNet;
using AsmResolver.DotNet.Builder;
using AsmResolver.DotNet.Signatures;
using AsmResolver.PE.Builder;
using AsmResolver.PE.DotNet.Metadata;
using Il2CppInterop.Generator.Contexts;
using Il2CppInterop.Generator.Utils;

namespace Il2CppInterop.Generator.Passes;

public static class Pass90WriteToDisk
{
    public static void DoPass(RewriteGlobalContext context, GeneratorOptions options)
    {
        var targetAttributeConstructor = typeof(TargetFrameworkAttribute).GetConstructor([typeof(string)]);

        foreach (var asmContext in context.Assemblies)
        {
            var module = asmContext.NewAssembly.ManifestModule!;

            // Add TargetFrameworkAttribute to the assembly.
            {
                var importedConstructor = (ICustomAttributeType)module.DefaultImporter.ImportMethod(targetAttributeConstructor);

                CustomAttribute targetFrameworkAttribute = new(importedConstructor, new());

                CustomAttributeArgument fixedArgument = new(module.CorLibTypeFactory.String, module.OriginalTargetRuntime.ToString());
                targetFrameworkAttribute.Signature!.FixedArguments.Add(fixedArgument);

                CustomAttributeNamedArgument namedArgument = new(
                    CustomAttributeArgumentMemberType.Property,
                    nameof(TargetFrameworkAttribute.FrameworkDisplayName),
                    module.CorLibTypeFactory.String,
                    new(module.CorLibTypeFactory.String, CorlibReferences.TargetFrameworkName));
                targetFrameworkAttribute.Signature.NamedArguments.Add(namedArgument);

                asmContext.NewAssembly.CustomAttributes.Add(targetFrameworkAttribute);
            }

            // Rewrite corlib references.
            foreach (var reference in module.AssemblyReferences)
            {
                // System.Private.CoreLib needs rewriting because references can get created during the rewrite process.
                // mscorlib and netstandard are included for completeness.
                if (reference.Name?.Value is "System.Private.CoreLib" or "mscorlib" or "netstandard")
                {
                    CorlibReferences.RewriteCorlibReference(reference);
                    continue;
                }
            }

            // Optimize macros in all methods and assign tokens.
            foreach (var type in module.GetAllTypes())
            {
                foreach (var method in type.Methods)
                {
                    method.CilMethodBody?.Instructions.OptimizeMacros();
                    module.TokenAllocator.AssignNextAvailableToken(method);
                }
            }
        }

        var assembliesToProcess = context.Assemblies
            .Where(it => !options.AdditionalAssembliesBlacklist.Contains(it.NewAssembly.Name!));

        void Processor(AssemblyRewriteContext assemblyContext)
        {
            var assembly = assemblyContext.NewAssembly;
            WriteDeterministic(assembly.ManifestModule!, Path.Combine(options.OutputDir ?? ".", $"{assembly.Name}.dll"));
        }

        if (options.Parallel)
        {
            Parallel.ForEach(assembliesToProcess, Processor);
        }
        else
        {
            foreach (var assemblyRewriteContext in assembliesToProcess)
            {
                Processor(assemblyRewriteContext);
            }
        }
    }

    private static void WriteDeterministic(ModuleDefinition module, string path)
    {
        var image = module.ToPEImage(new ManagedPEImageBuilder(ThrowErrorListener.Instance));
        var file = image.ToPEFile(new ManagedPEFileBuilder(ThrowErrorListener.Instance));
        file.FileHeader.TimeDateStamp = 0;
        using var buffer = new MemoryStream();
        file.Write(buffer);
        var guids = image.DotNetDirectory!.Metadata!.GetStream<GuidStream>();
        if (!guids.TryFindGuidIndex(module.Mvid, out var index))
            throw new InvalidOperationException($"Missing MVID slot in {module.Name}.");

        // Hash the complete PE, including its assembly name, with the timestamp and
        // random MVID zeroed. Use the #GUID heap location assigned by AsmResolver.
        var offset = checked((int)guids.Offset + ((int)index - 1) * GuidStream.GuidSize);
        Array.Clear(buffer.GetBuffer(), offset, GuidStream.GuidSize);
        using var sha256 = SHA256.Create();
        var hash = sha256.ComputeHash(buffer.GetBuffer(), 0, checked((int)buffer.Length));
        // Match the UUID version and variant bits used for deterministic .NET builds.
        hash[7] = (byte)((hash[7] & 0x0f) | 0x40);
        hash[8] = (byte)((hash[8] & 0x3f) | 0x80);
        Array.Resize(ref hash, GuidStream.GuidSize);
        module.Mvid = new Guid(hash);
        buffer.Position = offset;
        buffer.Write(hash, 0, GuidStream.GuidSize);
        using var output = File.Create(path);
        buffer.WriteTo(output);
    }
}
