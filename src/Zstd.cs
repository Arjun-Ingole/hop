using System;
using System.IO;
using System.Reflection;

namespace Hop
{
    /// <summary>
    /// zstd, for NixOS's initrd. ZstdSharp (MIT, github.com/oleg-st/ZstdSharp) is packed into hop.exe itself,
    /// so there's still just one file to ship.
    /// </summary>
    public static class Zstd
    {
        static Zstd()
        {
            AppDomain.CurrentDomain.AssemblyResolve += (sender, args) =>
            {
                var name = new AssemblyName(args.Name).Name;
                using (var stream = typeof(Zstd).Assembly.GetManifestResourceStream("Hop." + name + ".dll"))
                {
                    if (stream == null) return null;
                    var bytes = new byte[stream.Length];
                    var read = 0;
                    while (read < bytes.Length)
                    {
                        var count = stream.Read(bytes, read, bytes.Length - read);
                        if (count <= 0) break;
                        read += count;
                    }
                    if (read != bytes.Length) throw new InvalidDataException("hop's embedded copy of " + name + " is cut short.");
                    return Assembly.Load(bytes);
                }
            };
        }

        public static byte[] Decompress(byte[] data)
        {
            // The span points into the decompressor's own buffer, so it has to be copied before that is disposed.
            using (var decompressor = new ZstdSharp.Decompressor()) return decompressor.Unwrap(data).ToArray();
        }

        public static byte[] Compress(byte[] data)
        {
            using (var compressor = new ZstdSharp.Compressor(10)) return compressor.Wrap(data).ToArray();
        }
    }
}
