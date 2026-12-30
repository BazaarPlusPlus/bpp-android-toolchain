#nullable enable
using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.IO;
using System.Text;
using MelonLoader.Utils;

namespace MelonLoader.InternalUtils;

// Only UnityFS directories with plain blocks and embedded SerializedFile type trees
// are needed. A compressed bundle still exposes its revision in the plain header.
internal sealed class UnityGameReader
{
    internal UnityVersion Version { get; private set; }
    internal string? Company { get; private set; }
    internal string? Product { get; private set; }
    internal string? BundleVersion { get; private set; }

    private BinaryReader input = null!;
    private bool bigEndian = true;
    private Stream Stream => input.BaseStream;
    private int Int() => bigEndian ? BinaryPrimitives.ReverseEndianness(input.ReadInt32()) : input.ReadInt32();
    private long Long() => bigEndian ? BinaryPrimitives.ReverseEndianness(input.ReadInt64()) : input.ReadInt64();
    private void Skip(long count) => Stream.Seek(count, SeekOrigin.Current);
    private void Align(int size, long origin = 0) => Skip((origin - Stream.Position) & (size - 1));

    private string CString()
    {
        var text = new StringBuilder();
        for (int b; (b = input.ReadByte()) != 0; )
        {
            if (text.Length >= 4096) throw new InvalidDataException("Invalid Unity string");
            text.Append((char)b);
        }
        return text.ToString();
    }

    internal void Read(Stream source, bool bundle)
    {
        // Batch JNI reads, including the NUL-terminated revision.
        using var reader = new BinaryReader(new BufferedStream(source, 128));
        input = reader;
        if (!bundle || FindManagers()) ReadSerializedFile();
    }

    private bool FindManagers()
    {
        if (CString() != "UnityFS") return false;
        int format = Int();
        if (format < 6) return false;
        CString(); // player version
        if (UnityVersion.TryParse(CString(), out var revision)) Version = revision;
        long size = Long();
        int directorySize = Int();
        Int(); // uncompressed directory size
        int flags = Int();
        if ((flags & 0x3f) != 0 || !Stream.CanSeek) return false;

        if (format >= 7) Align(16);
        bool atEnd = (flags & 0x80) != 0;
        long data = Stream.Position + (atEnd ? 0 : directorySize);
        if ((flags & 0x200) != 0) data = (data + 15) & ~15L;
        if (atEnd) Stream.Position = size - directorySize;
        Skip(16); // content hash
        for (int blocks = Int(); blocks > 0; blocks--)
        {
            Skip(8);
            if ((BinaryPrimitives.ReverseEndianness(input.ReadUInt16()) & 0x3f) != 0) return false;
        }
        for (int entries = Int(); entries > 0; entries--)
        {
            long offset = Long();
            Skip(12); // size and flags
            if (CString() != "globalgamemanagers") continue;
            Stream.Position = checked(data + offset);
            return true;
        }
        return false;
    }

    private void ReadSerializedFile()
    {
        long start = Stream.Position;
        Skip(8);
        int format = Int();
        if (format < 9) return;
        long data = (uint)Int();
        bigEndian = input.ReadByte() != 0;
        Skip(3);
        if (format >= 22)
        {
            Skip(12);
            data = BinaryPrimitives.ReverseEndianness(input.ReadInt64());
            Skip(8);
        }
        if (UnityVersion.TryParse(CString(), out var revision) && Version == UnityVersion.MinVersion)
            Version = revision;
        Skip(4); // target platform
        if (format >= 13 && !input.ReadBoolean()) return;

        const int playerSettings = 129;
        int settingsIndex = -1;
        List<Node>? tree = null;
        int types = Int();
        for (int i = 0; i < types; i++)
        {
            int id = Int();
            if (format >= 16) Skip(1);
            if (format >= 17) Skip(2);
            if (format >= 13)
            {
                if (format < 16 ? id < 0 : id == 114) Skip(16);
                Skip(16);
            }
            var nodes = new List<Node>();
            if (format == 10 || format >= 12) ReadBlob(nodes, format, id == playerSettings);
            else ReadLegacy(nodes, 0);
            if (format >= 21) Skip(4L * Int());
            if (id == playerSettings) { tree = nodes; settingsIndex = i; }
        }
        if (tree == null) return;
        bool wide = format >= 14 || Int() != 0; // bigIDEnabled precedes the v9–13 object table
        for (int objects = Int(); objects > 0; objects--)
        {
            if (format >= 14) Align(4, start);
            Skip(wide ? 8 : 4);
            long offset = format >= 22 ? Long() : (uint)Int();
            long length = (uint)Int();
            int type = Int();
            if (format < 16) Skip(2); // class ID
            if (format < 17) Skip(2); // destroyed flag or script type index
            if (format is 15 or 16) Skip(1);
            if (type != (format >= 16 ? settingsIndex : playerSettings)) continue;
            Stream.Position = checked(start + data + offset);
            long limit = checked(Stream.Position + length);
            for (int i = 1; i < tree.Count && (Company == null || Product == null || BundleVersion == null);)
                i = ReadField(tree, i, start, limit);
            return;
        }
    }

    private readonly record struct Node(int Level, string? Name, int Size, bool Array, int Flags);

    private void ReadLegacy(List<Node> nodes, int level)
    {
        if (level > 255) throw new InvalidDataException();
        CString();
        string name = CString();
        int size = Int();
        Skip(4);
        bool array = (Int() & 1) != 0;
        Skip(4);
        nodes.Add(new(level, name, size, array, Int()));
        for (int children = Int(); children > 0; children--) ReadLegacy(nodes, level + 1);
    }

    private void ReadBlob(List<Node> nodes, int format, bool keep)
    {
        int count = Int(), bytes = Int();
        int stride = format >= 19 ? 32 : 24;
        long strings = Stream.Position + (long)count * stride;
        if (keep)
        {
            for (int i = 0; i < count; i++)
            {
                Skip(2);
                int level = input.ReadByte();
                bool array = (input.ReadByte() & 1) != 0;
                Skip(4);
                int offset = Int(), size = Int();
                Skip(4);
                int flags = Int();
                if (stride == 32) Skip(8);
                // Common Unity strings (high bit set) never name these three fields.
                string? name = null;
                if (level == 1 && offset >= 0 && offset < bytes)
                {
                    long next = Stream.Position;
                    Stream.Position = strings + offset;
                    name = CString();
                    Stream.Position = next;
                }
                nodes.Add(new(level, name, size, array, flags));
            }
        }
        Stream.Position = strings + bytes;
    }

    private int ReadField(List<Node> nodes, int index, long start, long limit)
    {
        Node node = nodes[index];
        int next = index + 1;
        while (next < nodes.Count && nodes[next].Level > node.Level) next++;
        if (node.Level == 1 && node.Name is "companyName" or "productName" or "bundleVersion")
        {
            int bytes = Int();
            if (bytes < 0 || bytes > limit - Stream.Position) throw new InvalidDataException();
            string value = Encoding.UTF8.GetString(input.ReadBytes(bytes));
            if (node.Name == "companyName") Company = value;
            else if (node.Name == "productName") Product = value;
            else BundleVersion = value;
            Align(4, start);
        }
        else if (node.Array)
        {
            int count = Int();
            if (count < 0 || count > limit - Stream.Position) throw new InvalidDataException();
            var element = nodes[index + 2]; // Array -> size, data
            if (element.Size > 0 && (element.Flags & 0x4000) == 0) Skip((long)count * element.Size);
            else for (int i = 0; i < count; i++) ReadField(nodes, index + 2, start, limit);
        }
        else if (node.Size >= 0) Skip(node.Size);
        else
        {
            for (int child = index + 1; child < next;) child = ReadField(nodes, child, start, limit);
        }
        if ((node.Flags & 0x4000) != 0) Align(4, start);
        if (Stream.Position > limit) throw new InvalidDataException();
        return next;
    }
}
