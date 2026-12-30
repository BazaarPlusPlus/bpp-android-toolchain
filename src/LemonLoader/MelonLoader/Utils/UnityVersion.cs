using System;
using System.Globalization;

namespace MelonLoader.Utils;

public readonly record struct UnityVersion(int Major, int Minor, int Build, char Type, int TypeNumber)
    : IComparable<UnityVersion>
{
    public static UnityVersion MinVersion => default;

    public static UnityVersion Parse(string value) =>
        TryParse(value, out var version) ? version : throw new FormatException($"Invalid Unity version: {value}");

    public static bool TryParse(string value, out UnityVersion version)
    {
        version = default;
        if (string.IsNullOrEmpty(value)) return false;
        static bool Number(ReadOnlySpan<char> text, out int n) =>
            int.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out n);

        var parts = value.Split('.');
        if (parts.Length != 3 || !Number(parts[0], out int major) || !Number(parts[1], out int minor))
            return false;
        var tail = parts[2].AsSpan();
        int i = 0;
        while (i < tail.Length && char.IsAsciiDigit(tail[i])) i++;
        if (!Number(tail[..i], out int build)) return false;
        char type = i < tail.Length ? tail[i] : '\0';
        int number = 0;
        if (i < tail.Length && (!"abcfpx".Contains(type) || !Number(tail[(i + 1)..], out number)))
            return false;
        version = new(major, minor, build, type, number);
        return true;
    }

    public string ToStringWithoutType() => $"{Major}.{Minor}.{Build}";
    public override string ToString() => Type == '\0' ? ToStringWithoutType() : $"{ToStringWithoutType()}{Type}{TypeNumber}";
    public int CompareTo(UnityVersion other) => (Major, Minor, Build, Type, TypeNumber)
        .CompareTo((other.Major, other.Minor, other.Build, other.Type, other.TypeNumber));
    public static bool operator <(UnityVersion a, UnityVersion b) => a.CompareTo(b) < 0;
    public static bool operator >(UnityVersion a, UnityVersion b) => a.CompareTo(b) > 0;
    public static bool operator <=(UnityVersion a, UnityVersion b) => a.CompareTo(b) <= 0;
    public static bool operator >=(UnityVersion a, UnityVersion b) => a.CompareTo(b) >= 0;
}
