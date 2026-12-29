using System.Diagnostics.Tracing;
using static TestSupport;

internal static class OfflineInteropTests
{
    internal static async Task RunAsync()
    {
        var root = CreateTestRoot();
        try
        {
            string Input(string name, string contents)
            {
                var path = Path.Combine(root, name);
                File.WriteAllText(path, contents);
                return path;
            }

            var unity = Directory.CreateDirectory(Path.Combine(root, "unity")).FullName;
            var tool = typeof(TestSupport).Assembly.Location;
            var executable = Path.ChangeExtension(tool, OperatingSystem.IsWindows() ? ".exe" : null);
            File.Copy(tool, Path.Combine(unity, "UnityEngine.dll"));
            var output = Path.Combine(root, "generated");
            string[] args = ["generate-interop", "--offline", "--output", output,
                "--game-assembly", Input("libil2cpp.so", "binary"),
                "--metadata", Input("global-metadata.dat", "metadata"),
                "--unity-version", "2022.3.62f2", "--unity-libraries", unity,
                "--cpp2il", executable, "--il2cppinterop-cli", tool];
            using var http = new HttpRequests();
            using var errors = new StringWriter();
            foreach (var option in new[] { "--unity-libraries", "--cpp2il", "--il2cppinterop-cli" })
            {
                var index = Array.IndexOf(args, option);
                errors.GetStringBuilder().Clear();
                AssertEqual(CliApplication.UsageError, await CliApplication.RunAsync(
                    [.. args[..index], .. args[(index + 2)..]], TextWriter.Null, errors));
                AssertTrue(errors.ToString().Contains(option), $"Missing diagnostic for {option}.");

                var invalid = args.ToArray();
                invalid[index + 1] = option switch
                {
                    "--unity-libraries" => Directory.CreateDirectory(Path.Combine(root, "empty")).FullName,
                    "--cpp2il" => Input("empty-tool", ""),
                    _ => Input("broken.dll", "invalid")
                };
                errors.GetStringBuilder().Clear();
                AssertTrue(await CliApplication.RunAsync(invalid, TextWriter.Null, errors) != CliApplication.Success &&
                    !errors.ToString().Contains("Running "), $"Invalid {option} reached a tool.");
            }
            AssertTrue(!Directory.Exists(output), "Rejected input published an export.");
            AssertEqual(CliApplication.Success, await CliApplication.RunAsync(args, TextWriter.Null, errors));
            var manifest = Path.Combine(output, InteropGenerationManifest.FileName);
            var first = File.ReadAllBytes(manifest);
            AssertEqual(CliApplication.Success, await CliApplication.RunAsync(args, TextWriter.Null, errors));
            AssertTrue(first.SequenceEqual(File.ReadAllBytes(manifest)), "Offline manifest changed between runs.");
            AssertTrue(File.ReadAllBytes(tool).SequenceEqual(File.ReadAllBytes(Path.Combine(output, "Game.dll"))),
                "Local generator output was altered.");
            AssertEqual(0, http.Count);
        }
        finally { Directory.Delete(root, true); }
    }

    private sealed class HttpRequests : EventListener
    {
        public int Count;
        protected override void OnEventSourceCreated(EventSource source)
        {
            if (source.Name == "System.Net.Http") EnableEvents(source, EventLevel.Informational);
        }

        protected override void OnEventWritten(EventWrittenEventArgs data)
        {
            if (data.EventName == "RequestStart") Interlocked.Increment(ref Count);
        }
    }
}
