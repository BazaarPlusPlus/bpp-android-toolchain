using System.Buffers.Binary;
using System.Text;

static class Fixtures
{
    private static void Big(BinaryWriter w, int n) => w.Write(BinaryPrimitives.ReverseEndianness(n));
    private static void Big(BinaryWriter w, long n) => w.Write(BinaryPrimitives.ReverseEndianness(n));
    private static void Text(BinaryWriter w, string text) => w.Write(Encoding.UTF8.GetBytes(text + "\0"));

    internal static byte[] Managers(int format = 17, bool tree = true)
    {
        using var output = new MemoryStream();
        using var w = new BinaryWriter(output);
        int header = format >= 22 ? 48 : 20;
        output.Position = header;
        Text(w, "2021.3.0f1");
        w.Write(13);
        if (format >= 13) w.Write(tree);
        w.Write(1);
        w.Write(129);
        if (format >= 16) w.Write(false);
        if (format >= 17) w.Write((short)-1);
        if (format >= 13) w.Write(new byte[16]);
        if (tree)
        {
            using var names = new MemoryStream();
            using var strings = new BinaryWriter(names);
            bool legacy = format is 9 or 11;
            void Node(byte level, string type, string name, int size, int children, int flags = 0)
            {
                if (legacy)
                {
                    Text(w, type); Text(w, name); w.Write(size); w.Write(0);
                    w.Write(type == "Array" ? 1 : 0); w.Write(1); w.Write(flags); w.Write(children);
                    return;
                }
                w.Write((short)1); w.Write(level); w.Write(type == "Array");
                w.Write((int)names.Position); Text(strings, type);
                w.Write((int)names.Position); Text(strings, name);
                w.Write(size); w.Write(0); w.Write(flags);
                if (format >= 19) w.Write(0L);
            }
            long blob = output.Position;
            if (!legacy) { w.Write(18); w.Write(0); }
            Node(0, "PlayerSettings", "Base", -1, 5);
            Node(1, "int", "orientation", 4, 0);
            foreach (string field in new[] { "productName", "other", "bundleVersion", "companyName" })
            {
                Node(1, "string", field, -1, 1);
                Node(2, "Array", "Array", -1, 2, 0x4000);
                Node(3, "int", "size", 4, 0);
                Node(3, "char", "data", 1, 0);
            }
            if (!legacy)
            {
                output.Position = blob + 4; w.Write((int)names.Length);
                output.Position = output.Length; w.Write(names.ToArray());
            }
            if (format >= 21) w.Write(0);
        }
        if (format < 14) w.Write(0);
        w.Write(1);
        if (format >= 14) while (output.Position % 4 != 0) w.Write((byte)0);
        if (format >= 14) w.Write(11L); else w.Write(11);
        if (format >= 22) w.Write(8L); else w.Write(8);
        long length = output.Position;
        w.Write(0); w.Write(format >= 16 ? 0 : 129);
        if (format < 16) w.Write((short)129);
        if (format < 17) w.Write((short)0);
        if (format is 15 or 16) w.Write(false);
        w.Write(new byte[16]);
        int data = (int)(output.Position + 15) & ~15;
        output.Position = data + 8;
        w.Write(37);
        foreach (string value in new[] { "Fixture Game", "ignored", "1.2.3", "Fixture Studio" })
        {
            byte[] bytes = Encoding.UTF8.GetBytes(value);
            w.Write(bytes.Length); w.Write(bytes);
            while (output.Position % 4 != 0) w.Write((byte)0);
        }
        output.Position = length; w.Write((int)output.Length - data - 8);
        output.Position = 0;
        Big(w, format >= 22 ? 0 : data - header); Big(w, format >= 22 ? 0 : (int)output.Length);
        Big(w, format); Big(w, format >= 22 ? 0 : data); w.Write(0);
        if (format >= 22) { Big(w, data - header); Big(w, output.Length); Big(w, (long)data); w.Write(0L); }
        return output.ToArray();
    }

    internal static byte[] CompressedHeader()
    {
        using var output = new MemoryStream();
        using var w = new BinaryWriter(output);
        Text(w, "UnityFS"); Big(w, 8); Text(w, "5.x.x"); Text(w, "6000.3.27f2");
        Big(w, 8192L); Big(w, 211); Big(w, 487); Big(w, 0x243);
        output.SetLength(8192);
        return output.ToArray();
    }

    internal static byte[] Bundle(byte[] managers, string name = "globalgamemanagers")
    {
        using var output = new MemoryStream();
        using var w = new BinaryWriter(output);
        Text(w, "UnityFS"); Big(w, 6); Text(w, "5.x.x"); Text(w, "2021.3.0f1");
        long header = output.Position;
        int directory = 16 + 4 + 10 + 4 + 20 + name.Length + 1;
        Big(w, header + 20 + directory + managers.Length + 7);
        Big(w, directory); Big(w, directory); Big(w, 0x40);
        w.Write(new byte[16]); Big(w, 1); Big(w, managers.Length + 7); Big(w, managers.Length + 7); w.Write((short)0);
        Big(w, 1); Big(w, 7L); Big(w, (long)managers.Length); Big(w, 4); Text(w, name);
        w.Write(new byte[7]); w.Write(managers);
        return output.ToArray();
    }
}
