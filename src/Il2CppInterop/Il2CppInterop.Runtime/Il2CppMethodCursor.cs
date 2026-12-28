using System;
using System.Collections.Generic;

namespace Il2CppInterop.Runtime;

/// <summary>
/// Resumable enumeration of one class's methods.
/// </summary>
/// <remarks>
/// A generated type initializer looks up each method of its class in turn. Restarting the enumeration for every
/// lookup is quadratic in the method count, so the current class keeps its native iterator between lookups.
/// Methods the iterator has passed are indexed by name in native order. A lookup reads those before advancing, so
/// every call order yields the same candidates, in the same order, as a scan from the start of the class.
/// </remarks>
internal sealed unsafe class Il2CppMethodCursor
{
    [ThreadStatic] private static Il2CppMethodCursor? ourCurrent;

    private readonly IntPtr myClass;
    private readonly delegate*<IntPtr, ref IntPtr, IntPtr> myNextMethod;
    private readonly delegate*<IntPtr, string?> myGetName;
    private readonly Dictionary<string, List<IntPtr>> myPassedMethods = new(StringComparer.Ordinal);
    private IntPtr myIterator;
    private bool myCompleted;

    internal Il2CppMethodCursor(IntPtr clazz, delegate*<IntPtr, ref IntPtr, IntPtr> nextMethod,
        delegate*<IntPtr, string?> getName)
    {
        myClass = clazz;
        myNextMethod = nextMethod;
        myGetName = getName;
    }

    /// <summary>Returns this thread's cursor for the class, replacing the cursor of any other class.</summary>
    internal static Il2CppMethodCursor ForClass(IntPtr clazz)
    {
        var current = ourCurrent;
        if (current == null || current.myClass != clazz)
            ourCurrent = current = new Il2CppMethodCursor(clazz, &IL2CPP.il2cpp_class_get_methods,
                &IL2CPP.il2cpp_method_get_name_);
        return current;
    }

    /// <summary>Returns the method at <paramref name="index"/> among those with this name, or zero.</summary>
    internal IntPtr GetCandidate(string name, int index)
    {
        if (myPassedMethods.TryGetValue(name, out var passed) && index < passed.Count)
            return passed[index];

        var remaining = index - (passed?.Count ?? 0);
        while (!myCompleted)
        {
            var method = myNextMethod(myClass, ref myIterator);
            if (method == IntPtr.Zero)
            {
                myCompleted = true;
                break;
            }

            var methodName = myGetName(method);
            if (methodName == null) continue;
            if (!myPassedMethods.TryGetValue(methodName, out var methods))
                myPassedMethods.Add(methodName, methods = new List<IntPtr>(1));
            methods.Add(method);
            if (methodName == name && remaining-- == 0)
                return method;
        }

        return IntPtr.Zero;
    }
}
