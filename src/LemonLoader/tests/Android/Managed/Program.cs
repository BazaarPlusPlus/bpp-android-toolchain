var expected = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "VERSION")).Trim();
if (MelonLoader.Properties.BuildInfo.Version != expected ||
    typeof(MelonLoader.Properties.BuildInfo).Assembly.GetName().Version != Version.Parse(expected + ".0"))
    throw new Exception("BuildInfo or assembly version differs from VERSION");
Console.WriteLine($"PASS BuildInfo SemVersion {expected}");
LoaderBehaviorTests.Run();
