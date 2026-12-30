using System.IO.Compression;
using MelonLoader;
using MelonLoader.InternalUtils;
using MelonLoader.Utils;

byte[] managers = Fixtures.Managers();
byte[] compressed = Fixtures.CompressedHeader();
if (args.Length == 1)
{
    using var apk = ZipFile.OpenRead(args[0]);
    using var asset = apk.GetEntry("assets/bin/Data/data.unity3d")!.Open();
    compressed = new byte[128];
    asset.ReadExactly(compressed);
}
var invalidSignature = (byte[])compressed.Clone();
invalidSignature[0] = (byte)'X';
var invalidFormat = Fixtures.Managers(9);
invalidFormat[11] = 8;
foreach (var (data, bundle) in new[] { (invalidSignature, true), (invalidFormat, false) })
{
    var reader = new UnityGameReader();
    reader.Read(new MemoryStream(data), bundle);
    if (reader.Version != UnityVersion.MinVersion) throw new Exception("Invalid header accepted");
}
if (!UnityVersion.TryParse("6000.3.27f2", out var unity) || unity.Type != 'f' || unity.TypeNumber != 2 ||
    unity.ToStringWithoutType() != "6000.3.27" || unity <= UnityVersion.Parse("6000.3.27f1") ||
    UnityVersion.TryParse("6000.3.27f", out _)) throw new Exception("Unity version parsing");
var scenarios = new (string Name, string Path, byte[] Data, bool Settings, string? Revision)[]
{
    ("compressed Unity 6", "data.unity3d", compressed, false, "6000.3.27f2"),
    ("stripped v22", "globalgamemanagers", Fixtures.Managers(22, false), false, "2021.3.0f1"),
    ("standalone", "globalgamemanagers", managers, true, "2021.3.0f1"),
    ("legacy standalone", "mainData", managers, true, "2021.3.0f1"),
    ("uncompressed bundle", "data.unity3d", Fixtures.Bundle(managers), true, "2021.3.0f1"),
    ("bundle without managers", "data.unity3d", Fixtures.Bundle(managers, "other"), false, "2021.3.0f1"),
    ("invalid file", "globalgamemanagers", new byte[64], false, null),
    ("invalid bundle", "data.unity3d", new byte[64], false, null)
};
int failures = 0;
Environment.SetEnvironmentVariable("MELONLOADER_APK_UPDATE_TOKEN", null);
foreach (var scenario in scenarios.Concat(Enumerable.Range(9, 14).Select(v =>
    (Name: $"SerializedFile v{v}", Path: "globalgamemanagers", Data: Fixtures.Managers(v), Settings: true, Revision: (string?)"2021.3.0f1"))))
{
    foreach (var property in typeof(UnityInformationHandler).GetProperties())
        property.SetValue(null, property.PropertyType.IsValueType ? Activator.CreateInstance(property.PropertyType) : null);
    APKAssetManager.Files.Clear();
    APKAssetManager.Opened.Clear();
    MelonDebug.Errors.Clear();
    APKAssetManager.Files.Add("bin/Data/" + scenario.Path, scenario.Data);
    UnityInformationHandler.Setup();
    bool valuesMatch = UnityInformationHandler.GameName == "Fixture Game" &&
        UnityInformationHandler.GameDeveloper == "Fixture Studio" &&
        UnityInformationHandler.GameVersion == "1.2.3";
    bool fallback = UnityInformationHandler.GameName == "UNKNOWN" &&
        UnityInformationHandler.GameDeveloper == "UNKNOWN" &&
        UnityInformationHandler.GameVersion == "UNKNOWN";
    bool closed = APKAssetManager.Opened.Count > 0 && APKAssetManager.Opened.All(stream => stream.Closed);
    bool passed = closed && (scenario.Settings ? valuesMatch : fallback);
    if (scenario.Revision != null)
        passed &= MelonDebug.Errors.Count == 0 && APKAssetManager.Opened.Count == 1 &&
            UnityInformationHandler.EngineVersion.ToString() == scenario.Revision;
    if (scenario.Data == compressed)
        passed &= APKAssetManager.Opened.Count == 1 && APKAssetManager.Opened[0].BytesRead is > 0 and <= 128;
    Console.WriteLine($"{(passed ? "PASS" : "FAIL")} {scenario.Name}: engine={UnityInformationHandler.EngineVersion} allStreamsClosed={closed}");
    if (!passed)
    {
        failures++;
        foreach (string error in MelonDebug.Errors) Console.WriteLine(error);
    }
}
var cacheRoot = Path.Combine(Path.GetTempPath(), "lemon-gameinfo-" + Guid.NewGuid().ToString("N"));
Environment.SetEnvironmentVariable("MELONLOADER_BASE_DIR", cacheRoot);
Environment.SetEnvironmentVariable("MELONLOADER_APK_UPDATE_TOKEN", "apk-first");
try
{
    APKAssetManager.Files.Clear();
    APKAssetManager.Files.Add("bin/Data/globalgamemanagers", managers);
    UnityInformationHandler.Setup();
    var cacheFile = Path.Combine(cacheRoot, "MelonLoader", "GameInformation.json");
    if (!File.Exists(cacheFile)) throw new Exception("Parsed information was not cached.");
    APKAssetManager.Files.Clear();
    APKAssetManager.Opened.Clear();
    foreach (var property in typeof(UnityInformationHandler).GetProperties())
        property.SetValue(null, property.PropertyType.IsValueType ? Activator.CreateInstance(property.PropertyType) : null);
    UnityInformationHandler.Setup();
    if (UnityInformationHandler.GameName != "Fixture Game" || APKAssetManager.Opened.Count != 0)
        throw new Exception("Cached startup still read game assets.");
    if (AndroidGameInformationCache.Read("2022.1.0f1") != null)
        throw new Exception("Version override did not invalidate cache.");
    Environment.SetEnvironmentVariable("MELONLOADER_APK_UPDATE_TOKEN", "apk-next");
    if (AndroidGameInformationCache.Read(LoaderConfig.Current.UnityEngine.VersionOverride) != null)
        throw new Exception("APK update did not invalidate cache.");
    Environment.SetEnvironmentVariable("MELONLOADER_APK_UPDATE_TOKEN", "apk-first");
    File.WriteAllText(cacheFile, "invalid-json");
    if (AndroidGameInformationCache.Read(LoaderConfig.Current.UnityEngine.VersionOverride) != null)
        throw new Exception("Malformed cache accepted.");
    APKAssetManager.Files.Add("bin/Data/globalgamemanagers", managers);
    UnityInformationHandler.Setup();
    if (AndroidGameInformationCache.Read(LoaderConfig.Current.UnityEngine.VersionOverride) == null)
        throw new Exception("Malformed cache did not recover from real game data.");
    Console.WriteLine("PASS cache hit avoids assets; APK/override invalidation and malformed-cache recovery");
}
finally
{
    Environment.SetEnvironmentVariable("MELONLOADER_BASE_DIR", null);
    Environment.SetEnvironmentVariable("MELONLOADER_APK_UPDATE_TOKEN", null);
    if (Directory.Exists(cacheRoot)) Directory.Delete(cacheRoot, true);
}
return failures == 0 ? 0 : 1;
