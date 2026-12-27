using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;

namespace Hop
{
    /// <summary>
    /// Fast SHA-256 hashing using Windows CNG (hardware SHA-NI / AVX2 where available) and sector-aligned
    /// unbuffered disk reads so copied files are verified from the physical disk past Windows' memory cache.
    /// Called from the engine scripts as [Hop.FileCheck].
    /// </summary>
    public static class FileCheck
    {
        // Multiples of every sector size, as reading past the cache needs.
        const int SmallChunk = 64 * 1024;
        const int LargeChunk = 4 * 1024 * 1024;
        const int DoubleBufferThreshold = 256 * 1024;
        const string EmptySha256 = "E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855";

        /// <summary>Hardware-accelerated SHA-256 via Windows CNG, falling back to the default implementation.</summary>
        public static HashAlgorithm CreateSha256()
        {
            try { return new SHA256Cng(); }
            catch { return SHA256.Create(); }
        }

        public static string FormatHash(byte[] hash) => BitConverter.ToString(hash).Replace("-", "");

        /// <summary>Rewind and hash an open stream using CNG SHA-256 with a large double-buffered read pipeline.</summary>
        public static string Sha256Stream(Stream stream)
        {
            if (stream == null) throw new ArgumentNullException(nameof(stream));
            stream.Seek(0, SeekOrigin.Begin);
            if (stream.CanSeek && stream.Length == 0) return EmptySha256;

            int bufSize = stream.CanSeek && stream.Length <= SmallChunk ? SmallChunk : LargeChunk;
            if (!stream.CanSeek || stream.Length < DoubleBufferThreshold)
            {
                var buf = new byte[bufSize];
                using (var sha = CreateSha256())
                {
                    int n;
                    while ((n = stream.Read(buf, 0, buf.Length)) > 0)
                        sha.TransformBlock(buf, 0, n, null, 0);
                    sha.TransformFinalBlock(Array.Empty<byte>(), 0, 0);
                    return FormatHash(sha.Hash);
                }
            }

            // Overlap disk/cache reads with SHA-256 hashing on two buffers.
            var bufs = new[] { new byte[bufSize], new byte[bufSize] };
            int cur = 0;
            int curRead = stream.Read(bufs[0], 0, bufSize);
            using (var sha = CreateSha256())
            {
                while (curRead > 0)
                {
                    int next = 1 - cur;
                    var readTask = Task.Run(() => stream.Read(bufs[next], 0, bufSize));
                    sha.TransformBlock(bufs[cur], 0, curRead, null, 0);
                    curRead = readTask.GetAwaiter().GetResult();
                    cur = next;
                }
                sha.TransformFinalBlock(Array.Empty<byte>(), 0, 0);
                return FormatHash(sha.Hash);
            }
        }

        /// <summary>Fast cached SHA-256 of a file using CNG SHA-256 and large sequential reads.</summary>
        public static string Sha256File(string path)
        {
            string full = LongPath(path);
            using (var stream = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, SmallChunk, FileOptions.SequentialScan))
                return Sha256Stream(stream);
        }

        // Reusable per-thread aligned buffers avoid VirtualAlloc/VirtualFree and Gen 2 LOH churn across hundreds of files.
        sealed class AlignedSlot : IDisposable
        {
            public IntPtr Native;
            public byte[] Managed;
            public int Size;

            public AlignedSlot(int size)
            {
                Size = size;
                Native = VirtualAlloc(IntPtr.Zero, (UIntPtr)size, MemCommit | MemReserve, PageReadWrite);
                if (Native == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
                Managed = new byte[size];
            }

            public void Dispose()
            {
                if (Native != IntPtr.Zero)
                {
                    VirtualFree(Native, UIntPtr.Zero, MemRelease);
                    Native = IntPtr.Zero;
                }
            }

            ~AlignedSlot() => Dispose();
        }

        [ThreadStatic] static AlignedSlot smallSlot;
        [ThreadStatic] static AlignedSlot largeSlotA;
        [ThreadStatic] static AlignedSlot largeSlotB;

        static AlignedSlot GetSmallSlot() => smallSlot ?? (smallSlot = new AlignedSlot(SmallChunk));
        static AlignedSlot GetLargeSlotA() => largeSlotA ?? (largeSlotA = new AlignedSlot(LargeChunk));
        static AlignedSlot GetLargeSlotB() => largeSlotB ?? (largeSlotB = new AlignedSlot(LargeChunk));

        /// <summary>The SHA-256 of what's on the disk for this file, in upper-case hex as Get-FileHash gives it.</summary>
        public static string Sha256FromDisk(string path) => Sha256FromDisk(path, null, CancellationToken.None);

        internal static string Sha256FromDisk(string path, Action<long> onBytes, CancellationToken cancel)
        {
            string full = LongPath(path);
            using (var file = CreateFile(full, GenericRead, FileShareAll, IntPtr.Zero, OpenExisting, FileFlagNoBuffering | FileFlagSequentialScan, IntPtr.Zero))
            {
                if (file.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error(), $"Could not open {path} to check it.");
                long size = GetFileSizeEx(file, out long known) ? known : -1;
                if (size == 0) return EmptySha256;

                if (size > 0 && size <= SmallChunk)
                {
                    var slot = GetSmallSlot();
                    using (var sha = CreateSha256())
                    {
                        if (!ReadFile(file, slot.Native, SmallChunk, out int read, IntPtr.Zero))
                            throw new Win32Exception(Marshal.GetLastWin32Error(), $"Could not read {path} to check it.");
                        if (read > 0)
                        {
                            Marshal.Copy(slot.Native, slot.Managed, 0, read);
                            sha.TransformBlock(slot.Managed, 0, read, null, 0);
                            onBytes?.Invoke(read);
                        }
                        sha.TransformFinalBlock(Array.Empty<byte>(), 0, 0);
                        return FormatHash(sha.Hash);
                    }
                }

                // For larger files, double-buffer 4 MB unbuffered reads against CNG SHA-256 so disk I/O and CPU run in parallel.
                var slotA = GetLargeSlotA();
                if (size > 0 && size < DoubleBufferThreshold)
                {
                    using (var sha = CreateSha256())
                    {
                        while (true)
                        {
                            cancel.ThrowIfCancellationRequested();
                            if (!ReadFile(file, slotA.Native, LargeChunk, out int read, IntPtr.Zero))
                                throw new Win32Exception(Marshal.GetLastWin32Error(), $"Could not read {path} to check it.");
                            if (read == 0) break;
                            Marshal.Copy(slotA.Native, slotA.Managed, 0, read);
                            sha.TransformBlock(slotA.Managed, 0, read, null, 0);
                            onBytes?.Invoke(read);
                            if (read < LargeChunk) break;
                        }
                        sha.TransformFinalBlock(Array.Empty<byte>(), 0, 0);
                        return FormatHash(sha.Hash);
                    }
                }

                var slotB = GetLargeSlotB();
                var slots = new[] { slotA, slotB };
                int cur = 0;
                int curRead = ReadChunk(file, slots[0], path);
                using (var sha = CreateSha256())
                {
                    while (curRead > 0)
                    {
                        cancel.ThrowIfCancellationRequested();
                        int next = 1 - cur;
                        Task<int> nextTask = curRead == LargeChunk
                            ? Task.Run(() => ReadChunk(file, slots[next], path))
                            : null;
                        sha.TransformBlock(slots[cur].Managed, 0, curRead, null, 0);
                        onBytes?.Invoke(curRead);
                        if (nextTask == null) break;
                        curRead = nextTask.GetAwaiter().GetResult();
                        cur = next;
                    }
                    sha.TransformFinalBlock(Array.Empty<byte>(), 0, 0);
                    return FormatHash(sha.Hash);
                }
            }
        }

        static int ReadChunk(SafeFileHandle file, AlignedSlot slot, string path)
        {
            if (!ReadFile(file, slot.Native, slot.Size, out int read, IntPtr.Zero))
                throw new Win32Exception(Marshal.GetLastWin32Error(), $"Could not read {path} to check it.");
            if (read > 0) Marshal.Copy(slot.Native, slot.Managed, 0, read);
            return read;
        }

        internal static string LongPath(string path) =>
            path != null && path.Length >= 248 && !path.StartsWith(@"\\?\") && path.Length >= 2 && path[1] == ':'
                ? @"\\?\" + path : path;

        const uint GenericRead = 0x80000000, FileShareAll = 7, OpenExisting = 3;
        const uint FileFlagNoBuffering = 0x20000000, FileFlagSequentialScan = 0x08000000;
        const uint MemCommit = 0x1000, MemReserve = 0x2000, MemRelease = 0x8000, PageReadWrite = 0x04;

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode, EntryPoint = "CreateFileW")]
        static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetFileSizeEx(SafeFileHandle file, out long size);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool ReadFile(SafeFileHandle file, IntPtr buffer, int count, out int read, IntPtr overlapped);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr VirtualAlloc(IntPtr address, UIntPtr size, uint type, uint protect);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool VirtualFree(IntPtr address, UIntPtr size, uint type);
    }
}
