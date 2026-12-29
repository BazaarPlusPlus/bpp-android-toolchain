using Il2CppInterop.Runtime;

// Compares the resumable method enumeration with a scan from the start of the class.
internal static unsafe class MethodCursorTests
{
    private static string?[] ourMethods = Array.Empty<string?>();
    private static int ourNextCalls, ourNameCalls, ourTokenCalls;

    internal static void Run()
    {
        ourMethods = Enumerable.Range(0, 200).Select(index => (string?)$"Method{index}").ToArray();
        var cursor = CreateCursor();
        for (var index = ourMethods.Length - 1; index >= 0; index--)
            Assert(cursor.GetByToken(index) == Method(index), "Reverse token lookup differs.");
        for (var index = 0; index < ourMethods.Length; index++)
            Assert(cursor.GetByToken(index) == Method(index), "Repeated token lookup differs.");
        Assert(cursor.GetByToken(-1) == IntPtr.Zero && cursor.GetByToken(201) == IntPtr.Zero, "Token miss differs.");
        Assert(ourNextCalls == 201 && ourTokenCalls == 200 && ourNameCalls == 0, "Token scan restarted or decoded names.");
        Assert(cursor.GetCandidate("Method199", 0) == Method(199) && ourNextCalls == 201, "Name scan lost passed methods.");

        cursor = CreateCursor();
        ourNextCalls = 0;
        for (var index = 0; index < ourMethods.Length; index++)
            Assert(cursor.GetCandidate($"Method{index}", 0) == Method(index), "Sequential lookup differs.");
        Assert(ourNextCalls == ourMethods.Length, "Sequential lookups enumerated the class more than once.");
        for (var index = ourMethods.Length - 1; index >= 0; index--)
            Assert(cursor.GetCandidate($"Method{index}", 0) == Method(index), "Reverse lookup differs.");
        Assert(cursor.GetCandidate("Missing", 0) == IntPtr.Zero, "A missing method was found.");
        Assert(cursor.GetCandidate("Missing", 0) == IntPtr.Zero, "A repeated miss was found.");
        Assert(ourNextCalls == ourMethods.Length + 1, "A completed enumeration was restarted.");

        var random = new Random(20261228);
        for (var round = 0; round < 500; round++)
        {
            // Few names produce many overloads; null models a method without a name.
            ourMethods = Enumerable.Range(0, random.Next(0, 40))
                .Select(_ => random.Next(12) == 0 ? null : $"Name{random.Next(8)}").ToArray();
            cursor = CreateCursor();
            for (var lookup = 0; lookup < 60; lookup++)
            {
                var name = $"Name{random.Next(9)}";
                // A caller stops at the overload it wants, or reads one past the last.
                var stopAfter = random.Next(1, 6);
                var expected = Scan(name).Append(IntPtr.Zero).Take(stopAfter).ToArray();
                for (var index = 0; index < expected.Length; index++)
                    Assert(cursor.GetCandidate(name, index) == expected[index], "Candidate order differs from a full scan.");
            }
        }

        Console.WriteLine("PASS method cursor matches a full scan for sequential, reverse, random, overloaded and missing names");
    }

    private static IEnumerable<IntPtr> Scan(string name)
    {
        for (var index = 0; index < ourMethods.Length; index++)
            if (ourMethods[index] == name)
                yield return Method(index);
    }

    private static Il2CppMethodCursor CreateCursor() => new((IntPtr)1, &NextMethod, &GetName, &GetToken);

    private static IntPtr Method(int index) => (IntPtr)(0x1000 + index);

    private static IntPtr NextMethod(IntPtr clazz, ref IntPtr iterator)
    {
        ourNextCalls++;
        var index = (int)iterator;
        if (index >= ourMethods.Length) return IntPtr.Zero;
        iterator = (IntPtr)(index + 1);
        return Method(index);
    }

    private static uint GetToken(IntPtr method)
    {
        ourTokenCalls++;
        return (uint)method - 0x1000;
    }

    private static string? GetName(IntPtr method)
    {
        ourNameCalls++;
        return ourMethods[(int)method - 0x1000];
    }

    private static void Assert(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
