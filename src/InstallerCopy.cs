using System;
using System.Collections;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace Hop
{
    /// <summary>
    /// Copies ISO files to the FAT32/exFAT installer partition while hashing the source bytes on the fly
    /// with CNG SHA-256 (reading the ISO only once), then verifies every copied file back from the physical
    /// disk past Windows' memory cache (FILE_FLAG_NO_BUFFERING) against those exact source hashes.
    /// </summary>
    public static class InstallerCopy
    {
        const int SmallBufferBytes = 64 * 1024;
        const int LargeBufferBytes = 4 * 1024 * 1024;
        const long LargeFileThreshold = 2L * 1024 * 1024;

        sealed class FileEntry
        {
            public string SourcePath;
            public string DestPath;
            public string RelativePath;
            public string Name;
            public long Length;
            public string SourceHash;
        }

        /// <summary>
        /// Copies all files from sourceRoot to targetRoot (excluding any full paths in excludeFullPaths),
        /// computing each file's SHA-256 during the copy, then verifies every copied file from the disk.
        /// </summary>
        public static void CopyAndVerifyTree(string sourceRoot, string targetRoot, string[] excludeFullPaths, long expectedTotalBytes, string what, Hashtable sync)
        {
            var exclude = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (excludeFullPaths != null)
                foreach (var p in excludeFullPaths)
                    if (!string.IsNullOrEmpty(p)) exclude.Add(p);

            string srcBase = sourceRoot.TrimEnd('\\') + "\\";
            string dstBase = targetRoot.TrimEnd('\\') + "\\";

            // Recreate all directories (including hidden ones like .disk and empty directories, as robocopy /E does).
            var files = new List<FileEntry>();
            long actualTotal = 0;
            CollectTree(srcBase, dstBase, srcBase, exclude, files, ref actualTotal);

            long total = expectedTotalBytes > 0 ? expectedTotalBytes : actualTotal;
            ExecuteCopyAndVerify(files, total, what, sync);
        }

        /// <summary>
        /// Copies a specific list of files (used for Omarchy's HOPLIVE partition) into their matching
        /// relative paths under targetRoot, hashing on the fly and verifying every file back from disk.
        /// </summary>
        public static void CopyAndVerifyFiles(string sourceRoot, string targetRoot, string[] sourceFullPaths, long expectedTotalBytes, string what, Hashtable sync)
        {
            string srcBase = sourceRoot.TrimEnd('\\') + "\\";
            string dstBase = targetRoot.TrimEnd('\\') + "\\";

            var files = new List<FileEntry>();
            long actualTotal = 0;
            foreach (var full in sourceFullPaths ?? Array.Empty<string>())
            {
                if (string.IsNullOrEmpty(full)) continue;
                var fi = new FileInfo(full);
                string rel = full.StartsWith(srcBase, StringComparison.OrdinalIgnoreCase)
                    ? full.Substring(srcBase.Length)
                    : fi.Name;
                string dst = Path.Combine(dstBase, rel);
                string dir = Path.GetDirectoryName(dst);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                files.Add(new FileEntry
                {
                    SourcePath = full,
                    DestPath = dst,
                    RelativePath = rel,
                    Name = fi.Name,
                    Length = fi.Length,
                });
                actualTotal += fi.Length;
            }

            long total = expectedTotalBytes > 0 ? expectedTotalBytes : actualTotal;
            ExecuteCopyAndVerify(files, total, what, sync);
        }

        static void CollectTree(string srcDir, string dstBase, string srcBase, HashSet<string> exclude, List<FileEntry> files, ref long totalBytes)
        {
            var stack = new Stack<string>();
            stack.Push(srcDir);
            while (stack.Count > 0)
            {
                string current = stack.Pop();
                string relDir = current.Length > srcBase.Length ? current.Substring(srcBase.Length) : "";
                string dstDir = string.IsNullOrEmpty(relDir) ? dstBase : Path.Combine(dstBase, relDir);
                if (!string.IsNullOrEmpty(relDir)) Directory.CreateDirectory(dstDir);

                foreach (var sub in Directory.EnumerateDirectories(current))
                    stack.Push(sub);

                foreach (var file in Directory.EnumerateFiles(current))
                {
                    if (exclude.Contains(file)) continue;
                    var fi = new FileInfo(file);
                    string rel = file.Substring(srcBase.Length);
                    files.Add(new FileEntry
                    {
                        SourcePath = file,
                        DestPath = Path.Combine(dstBase, rel),
                        RelativePath = rel,
                        Name = fi.Name,
                        Length = fi.Length,
                    });
                    totalBytes += fi.Length;
                }
            }
        }

        static void ExecuteCopyAndVerify(List<FileEntry> files, long totalBytes, string what, Hashtable sync)
        {
            // Partition into large files (copied with 4 MB double-buffered pipeline) and small files (parallel workers).
            var large = new List<FileEntry>();
            var small = new List<FileEntry>();
            foreach (var f in files)
            {
                if (f.Length >= LargeFileThreshold) large.Add(f);
                else small.Add(f);
            }

            long copiedBytes = 0;
            Action updateCopyProgress = () =>
            {
                if (sync == null) return;
                long done = Interlocked.Read(ref copiedBytes);
                if (totalBytes > 0 && done > totalBytes) done = totalBytes;
                sync["Bytes"] = done;
                sync["TotalBytes"] = totalBytes;
                sync["Percent"] = totalBytes > 0 ? (int)Math.Min(100, 100.0 * done / totalBytes) : -1;
                sync["Status"] = string.Format("Copying {0}... {1:N1} of {2:N1} GB", what, done / (1024.0 * 1024.0 * 1024.0), totalBytes / (1024.0 * 1024.0 * 1024.0));
            };

            // Pass 1: Copy + compute source SHA-256 in a single read of the ISO.
            using (var timer = new Timer(_ => updateCopyProgress(), null, 150, 200))
            {
                updateCopyProgress();

                // Large files sequentially with double-buffered read vs (write + CNG hash) to keep disk writes contiguous.
                foreach (var f in large)
                    WithRetries(add => CopyAndHashLarge(f, add), n => Interlocked.Add(ref copiedBytes, n));

                // Small files in parallel across up to 4 workers to overlap metadata and small-I/O latency.
                if (small.Count > 0)
                {
                    int workers = Math.Min(4, Math.Max(1, Environment.ProcessorCount));
                    var queue = new ConcurrentQueue<FileEntry>(small);
                    var tasks = new Task[Math.Min(workers, small.Count)];
                    for (int i = 0; i < tasks.Length; i++)
                    {
                        tasks[i] = Task.Run(() =>
                        {
                            var buf = new byte[SmallBufferBytes];
                            using (var sha = FileCheck.CreateSha256())
                            {
                                while (queue.TryDequeue(out var entry))
                                {
                                    WithRetries(add => CopyAndHashSmall(entry, buf, sha, add), n => Interlocked.Add(ref copiedBytes, n));
                                }
                            }
                        });
                    }
                    try { Task.WaitAll(tasks); }
                    catch (AggregateException ex) { throw ex.GetBaseException(); }
                }
                updateCopyProgress();
            }

            // Pass 2: Verify every copied file back from the physical disk (FILE_FLAG_NO_BUFFERING) against its source hash.
            if (sync != null)
            {
                sync["Bytes"] = 0L;
                sync["TotalBytes"] = 0L;
            }
            long checkedBytes = 0;
            bool cacheReadsOnly = sync != null && sync["CacheReadsOnly"] is bool b && b;
            Action updateCheckProgress = () =>
            {
                if (sync == null) return;
                long done = Interlocked.Read(ref checkedBytes);
                if (totalBytes > 0 && done > totalBytes) done = totalBytes;
                sync["Status"] = string.Format("Checking the copy... {0:N1} of {1:N1} GB", done / (1024.0 * 1024.0 * 1024.0), totalBytes / (1024.0 * 1024.0 * 1024.0));
                sync["Percent"] = totalBytes > 0 ? (int)Math.Min(100, 100.0 * done / totalBytes) : -1;
            };

            Action<FileEntry> verifyOne = entry =>
            {
                var fi = new FileInfo(FileCheck.LongPath(entry.DestPath));
                if (!fi.Exists || fi.Length != entry.Length)
                    throw new IOException($"{entry.RelativePath} did not copy cleanly.");

                string diskHash;
                if (!Volatile.Read(ref cacheReadsOnly))
                {
                    try
                    {
                        diskHash = FileCheck.Sha256FromDisk(entry.DestPath, n => Interlocked.Add(ref checkedBytes, n), CancellationToken.None);
                    }
                    catch (Exception ex)
                    {
                        Volatile.Write(ref cacheReadsOnly, true);
                        if (sync != null)
                        {
                            sync["CacheReadsOnly"] = true;
                            if (sync["Log"] is IList log)
                                log.Add($"{DateTime.Now:HH:mm:ss}  Could not read the copy from the disk itself, so hop checks it the ordinary way: {ex.Message}");
                        }
                        diskHash = FileCheck.Sha256File(entry.DestPath);
                        Interlocked.Add(ref checkedBytes, entry.Length);
                    }
                }
                else
                {
                    diskHash = FileCheck.Sha256File(entry.DestPath);
                    Interlocked.Add(ref checkedBytes, entry.Length);
                }

                if (!string.Equals(diskHash, entry.SourceHash, StringComparison.OrdinalIgnoreCase))
                    throw new IOException($"{entry.Name} copied with damage. The drive may be failing. Check it for errors, then try again.");
            };

            using (var timer = new Timer(_ => updateCheckProgress(), null, 150, 200))
            {
                updateCheckProgress();

                // Large files sequentially (each already double-buffers 4 MB disk reads against CNG SHA-256).
                foreach (var f in large)
                    verifyOne(f);

                // Small files across up to 4 workers to hide per-file unbuffered CreateFile/ReadFile latency.
                if (small.Count > 0)
                {
                    int workers = Math.Min(4, Math.Max(1, Environment.ProcessorCount));
                    var queue = new ConcurrentQueue<FileEntry>(small);
                    var tasks = new Task[Math.Min(workers, small.Count)];
                    for (int i = 0; i < tasks.Length; i++)
                    {
                        tasks[i] = Task.Run(() =>
                        {
                            while (queue.TryDequeue(out var entry))
                                verifyOne(entry);
                        });
                    }
                    try { Task.WaitAll(tasks); }
                    catch (AggregateException ex) { throw ex.GetBaseException(); }
                }
                updateCheckProgress();
            }
        }

        /// <summary>
        /// Two more tries, two seconds apart, as robocopy had: antivirus can hold a new file for a moment. Each starts the file again.
        /// </summary>
        static void WithRetries(Action<Action<long>> copy, Action<long> onBytes)
        {
            for (int attempt = 1; ; attempt++)
            {
                long done = 0;
                try
                {
                    copy(n => { done += n; onBytes(n); });
                    return;
                }
                catch (Exception e) when (attempt < 3 && (e is IOException || e is UnauthorizedAccessException))
                {
                    onBytes(-done);
                    Thread.Sleep(2000);
                }
            }
        }

        static void CopyAndHashSmall(FileEntry entry, byte[] buf, System.Security.Cryptography.HashAlgorithm sha, Action<long> onBytes)
        {
            sha.Initialize();
            string srcPath = FileCheck.LongPath(entry.SourcePath);
            string dstPath = FileCheck.LongPath(entry.DestPath);
            using (var src = new FileStream(srcPath, FileMode.Open, FileAccess.Read, FileShare.Read, SmallBufferBytes, FileOptions.SequentialScan))
            using (var dst = new FileStream(dstPath, FileMode.Create, FileAccess.Write, FileShare.None, SmallBufferBytes))
            {
                int read;
                while ((read = src.Read(buf, 0, buf.Length)) > 0)
                {
                    dst.Write(buf, 0, read);
                    sha.TransformBlock(buf, 0, read, null, 0);
                    onBytes(read);
                }
            }
            sha.TransformFinalBlock(Array.Empty<byte>(), 0, 0);
            entry.SourceHash = FileCheck.FormatHash(sha.Hash);
        }

        static void CopyAndHashLarge(FileEntry entry, Action<long> onBytes)
        {
            var bufs = new[] { new byte[LargeBufferBytes], new byte[LargeBufferBytes] };
            string srcPath = FileCheck.LongPath(entry.SourcePath);
            string dstPath = FileCheck.LongPath(entry.DestPath);
            using (var sha = FileCheck.CreateSha256())
            using (var src = new FileStream(srcPath, FileMode.Open, FileAccess.Read, FileShare.Read, SmallBufferBytes, FileOptions.SequentialScan))
            using (var dst = new FileStream(dstPath, FileMode.Create, FileAccess.Write, FileShare.None, SmallBufferBytes))
            {
                int cur = 0;
                int curRead = src.Read(bufs[0], 0, LargeBufferBytes);
                while (curRead > 0)
                {
                    int next = 1 - cur;
                    // Overlap reading the next 4 MB from the ISO with writing and hashing the current 4 MB.
                    var readTask = Task.Run(() => src.Read(bufs[next], 0, LargeBufferBytes));
                    var hashTask = Task.Run(() => sha.TransformBlock(bufs[cur], 0, curRead, null, 0));
                    dst.Write(bufs[cur], 0, curRead);
                    hashTask.GetAwaiter().GetResult();
                    onBytes(curRead);
                    curRead = readTask.GetAwaiter().GetResult();
                    cur = next;
                }
                sha.TransformFinalBlock(Array.Empty<byte>(), 0, 0);
                entry.SourceHash = FileCheck.FormatHash(sha.Hash);
            }
        }
    }
}
