using System;
using System.Collections;
using System.Collections.Concurrent;
using System.IO;
using System.Net;
using System.Threading;
using System.Threading.Tasks;

namespace Hop
{
    /// <summary>A download that got part of the way, with that part kept.</summary>
    public sealed class DownloadInterruptedException : IOException
    {
        public DownloadInterruptedException(string message, Exception inner) : base(message, inner) { }
    }

    public sealed class HeadInfo
    {
        public string FinalUrl;
        public long ContentLength;
        public bool AcceptsRanges;
    }

    /// <summary>
    /// Multi-connection HTTPS range downloader with strict HTTPS-only redirects, dynamic chunk scheduling,
    /// resumable chunk tracking, and clean fallback to curl.exe when a server doesn't support ranges.
    /// The caller still verifies the official SHA-256 checksum on the final file.
    /// </summary>
    public static class FastDownload
    {
        const long MinParallelBytes = 16L * 1024 * 1024;
        // Enough to get past a server's limit for each connection, and few enough to be a fair guest on volunteers' mirrors.
        const int DefaultConnections = 4;
        const int MinChunkBytes = 8 * 1024 * 1024;
        const int MaxChunkBytes = 32 * 1024 * 1024;
        const int ReadBufferBytes = 256 * 1024;
        const int RequestTimeoutMs = 30000;
        const int ReadWriteTimeoutMs = 30000;
        const int MaxChunkAttempts = 4;

        static readonly object cancelLock = new object();
        static CancellationTokenSource activeCancel;

        /// <summary>Cancels any in-progress multi-connection download immediately.</summary>
        public static void CancelActive()
        {
            lock (cancelLock)
            {
                try { activeCancel?.Cancel(); } catch { }
            }
        }

        static void EnsureHttps(Uri uri)
        {
            if (uri == null || !uri.IsAbsoluteUri || !string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Refusing to download from a non-HTTPS address.");
        }

        /// <summary>
        /// Follows up to 10 redirects manually so every single hop is verified to stay HTTPS.
        /// Returns the final HTTPS response; caller must dispose it.
        /// </summary>
        static HttpWebResponse SendHttps(string url, string method, long? rangeStart, long? rangeEnd, CancellationToken cancel, out HttpWebRequest sent)
        {
            sent = null;
            string current = url;
            for (int hops = 0; hops < 10; hops++)
            {
                cancel.ThrowIfCancellationRequested();
                if (!Uri.TryCreate(current, UriKind.Absolute, out Uri uri))
                    throw new InvalidOperationException("Refusing to download from an unexpected address.");
                EnsureHttps(uri);

                var req = (HttpWebRequest)WebRequest.Create(uri);
                sent = req;
                req.Method = method;
                req.AllowAutoRedirect = false;
                req.Timeout = RequestTimeoutMs;
                req.ReadWriteTimeout = ReadWriteTimeoutMs;
                req.KeepAlive = true;
                req.UserAgent = "hop";
                if (rangeStart.HasValue && rangeEnd.HasValue)
                    req.AddRange(rangeStart.Value, rangeEnd.Value);

                using (cancel.Register(() => { try { req.Abort(); } catch { } }))
                {
                    HttpWebResponse resp;
                    try
                    {
                        resp = (HttpWebResponse)req.GetResponse();
                    }
                    catch (WebException ex) when (ex.Response is HttpWebResponse errResp)
                    {
                        int code = (int)errResp.StatusCode;
                        if (code >= 300 && code < 400 && !string.IsNullOrEmpty(errResp.Headers["Location"]))
                        {
                            string loc = errResp.Headers["Location"];
                            errResp.Dispose();
                            current = new Uri(uri, loc).AbsoluteUri;
                            continue;
                        }
                        throw;
                    }

                    int status = (int)resp.StatusCode;
                    if (status >= 300 && status < 400 && !string.IsNullOrEmpty(resp.Headers["Location"]))
                    {
                        string loc = resp.Headers["Location"];
                        resp.Dispose();
                        current = new Uri(uri, loc).AbsoluteUri;
                        continue;
                    }
                    EnsureHttps(resp.ResponseUri);
                    return resp;
                }
            }
            throw new InvalidOperationException("Too many redirects while contacting the download server.");
        }

        /// <summary>
        /// Asks for the first byte, following only HTTPS redirects, to learn the final URL, the size, and whether the server
        /// really sends parts. Not HEAD: some servers sign the address they redirect to for one kind of request only.
        /// </summary>
        public static HeadInfo Probe(string url)
        {
            // Cancel has to work here too: a server that's slow to answer is when people click it.
            var cts = new CancellationTokenSource();
            lock (cancelLock) activeCancel = cts;
            try
            {
                using (var resp = SendHttps(url, "GET", 0, 0, cts.Token, out HttpWebRequest sent))
                {
                    // "bytes 0-0/3335405568". A server that ignores the range answers 200, with the whole file on its way.
                    long total = 0;
                    string range = resp.Headers["Content-Range"] ?? "";
                    bool accepts = resp.StatusCode == HttpStatusCode.PartialContent && long.TryParse(range.Substring(range.LastIndexOf('/') + 1), out total) && total > 0;
                    if (resp.StatusCode == HttpStatusCode.OK) total = resp.ContentLength;
                    var info = new HeadInfo
                    {
                        FinalUrl = resp.ResponseUri.AbsoluteUri,
                        ContentLength = total > 0 ? total : 0,
                        AcceptsRanges = accepts,
                    };
                    // Closing it would read the rest first.
                    if (!accepts) sent.Abort();
                    return info;
                }
            }
            finally
            {
                lock (cancelLock) { if (activeCancel == cts) activeCancel = null; }
                cts.Dispose();
            }
        }

        /// <summary>
        /// Downloads a file over multiple parallel HTTPS range connections.
        /// Returns true on complete success, false if the server does not support parallel ranges
        /// (so the caller should fall back to curl.exe). Throws OperationCanceledException on cancel.
        /// </summary>
        public static bool Download(string url, string partPath, long totalSize, string displayName, Hashtable sync, int connections = DefaultConnections)
        {
            if (totalSize < MinParallelBytes) return false;
            EnsureHttps(new Uri(url));

            if (ServicePointManager.DefaultConnectionLimit < connections + 4)
                ServicePointManager.DefaultConnectionLimit = connections + 4;
            ServicePointManager.Expect100Continue = false;

            string statePath = partPath + ".chunks";
            int chunkBytes = ChooseChunkBytes(totalSize, connections);
            int chunkCount = (int)((totalSize + chunkBytes - 1) / chunkBytes);
            bool[] completed = new bool[chunkCount];
            long alreadyDone = 0;

            bool partExists = File.Exists(partPath);
            if (partExists)
            {
                // A partial file without our chunk map belongs to curl's sequential resume; don't overwrite it.
                if (!File.Exists(statePath) || !LoadChunkMap(statePath, totalSize, chunkBytes, completed))
                    return false;
                if (new FileInfo(partPath).Length != totalSize)
                    return false;
                for (int i = 0; i < chunkCount; i++)
                    if (completed[i]) alreadyDone += ChunkLength(i, chunkBytes, totalSize);
            }
            else
            {
                TryDelete(statePath);
                // Pre-allocate the target size once (non-sparse on NTFS) so parallel writes don't race on EOF.
                using (var create = new FileStream(partPath, FileMode.Create, FileAccess.Write, FileShare.ReadWrite))
                    create.SetLength(totalSize);
                SaveChunkMap(statePath, totalSize, chunkBytes, completed);
            }

            var queue = new ConcurrentQueue<int>();
            for (int i = 0; i < chunkCount; i++)
                if (!completed[i]) queue.Enqueue(i);

            if (queue.IsEmpty)
            {
                TryDelete(statePath);
                return true;
            }

            var cts = new CancellationTokenSource();
            lock (cancelLock) activeCancel = cts;
            if (sync != null) sync["DownloadCancel"] = cts;

            long bytesDone = alreadyDone;
            int unsupportedRange = 0;
            Exception fatal = null;
            object mapLock = new object();
            long lastSavedChunks = 0;
            long completedChunks = 0;

            Action updateProgress = () =>
            {
                if (sync == null) return;
                long done = Interlocked.Read(ref bytesDone);
                if (done > totalSize) done = totalSize;
                sync["Bytes"] = done;
                sync["TotalBytes"] = totalSize;
                sync["Percent"] = (int)Math.Min(100, 100.0 * done / totalSize);
                sync["Status"] = totalSize < (1L << 30)
                    ? string.Format("Downloading {0}... {1:N0} of {2:N0} MB", displayName, done / (1024.0 * 1024.0), totalSize / (1024.0 * 1024.0))
                    : string.Format("Downloading {0}... {1:N1} of {2:N1} GB", displayName, done / (1024.0 * 1024.0 * 1024.0), totalSize / (1024.0 * 1024.0 * 1024.0));
            };

            try
            {
                updateProgress();
                using (var timer = new Timer(_ => updateProgress(), null, 200, 200))
                {
                    int workerCount = Math.Min(connections, Math.Max(1, queue.Count));
                    int alive = workerCount;
                    var tasks = new Task[workerCount];
                    Action work = () =>
                    {
                        var buffer = new byte[ReadBufferBytes];
                        using (var fs = new FileStream(partPath, FileMode.Open, FileAccess.Write, FileShare.ReadWrite, ReadBufferBytes))
                        {
                            while (!cts.IsCancellationRequested && queue.TryDequeue(out int idx))
                            {
                                long start = (long)idx * chunkBytes;
                                long len = ChunkLength(idx, chunkBytes, totalSize);
                                long end = start + len - 1;
                                bool ok = false;

                                for (int attempt = 1; attempt <= MaxChunkAttempts && !cts.IsCancellationRequested; attempt++)
                                {
                                    long chunkWritten = 0;
                                    try
                                    {
                                        using (var resp = SendHttps(url, "GET", start, end, cts.Token, out HttpWebRequest sent))
                                        // So that Cancel doesn't wait for a server that has gone quiet.
                                        using (cts.Token.Register(() => { try { sent.Abort(); } catch { } }))
                                        {
                                            if (resp.StatusCode != HttpStatusCode.PartialContent)
                                            {
                                                Interlocked.Exchange(ref unsupportedRange, 1);
                                                cts.Cancel();
                                                return;
                                            }
                                            fs.Seek(start, SeekOrigin.Begin);
                                            using (var net = resp.GetResponseStream())
                                            {
                                                while (chunkWritten < len)
                                                {
                                                    cts.Token.ThrowIfCancellationRequested();
                                                    int want = (int)Math.Min(buffer.Length, len - chunkWritten);
                                                    int read = net.Read(buffer, 0, want);
                                                    if (read == 0) break;
                                                    fs.Write(buffer, 0, read);
                                                    chunkWritten += read;
                                                    Interlocked.Add(ref bytesDone, read);
                                                }
                                            }
                                        }
                                        if (chunkWritten == len)
                                        {
                                            ok = true;
                                            break;
                                        }
                                        // Short read: roll back progress for this chunk and retry.
                                        Interlocked.Add(ref bytesDone, -chunkWritten);
                                    }
                                    catch (OperationCanceledException)
                                    {
                                        Interlocked.Add(ref bytesDone, -chunkWritten);
                                        throw;
                                    }
                                    catch (Exception ex)
                                    {
                                        Interlocked.Add(ref bytesDone, -chunkWritten);
                                        if (cts.IsCancellationRequested) return;
                                        // The server objects to this many at once. The others carry on, and take this part later.
                                        if (IsRefusal(ex) && LeaveIfOthers(ref alive))
                                        {
                                            queue.Enqueue(idx);
                                            return;
                                        }
                                        if (attempt >= MaxChunkAttempts)
                                        {
                                            Interlocked.CompareExchange(ref fatal, ex, null);
                                            cts.Cancel();
                                            return;
                                        }
                                        Thread.Sleep(Math.Min(4000, attempt * 1000));
                                    }
                                }

                                if (!ok)
                                {
                                    if (!cts.IsCancellationRequested)
                                    {
                                        Interlocked.CompareExchange(ref fatal, new IOException($"Incomplete chunk {idx}."), null);
                                        cts.Cancel();
                                    }
                                    return;
                                }

                                long nowDone;
                                lock (mapLock)
                                {
                                    completed[idx] = true;
                                    nowDone = ++completedChunks;
                                    if (nowDone - lastSavedChunks >= 4)
                                    {
                                        SaveChunkMap(statePath, totalSize, chunkBytes, completed);
                                        lastSavedChunks = nowDone;
                                    }
                                }
                            }
                            fs.Flush(false);
                        }
                    };
                    for (int w = 0; w < workerCount; w++)
                    {
                        tasks[w] = Task.Run(work);
                    }
                    Task.WaitAll(tasks);
                    // A part handed back after the others had finished.
                    while (!queue.IsEmpty && !cts.IsCancellationRequested) { Volatile.Write(ref alive, 1); work(); }
                }

                if (Volatile.Read(ref unsupportedRange) != 0)
                {
                    TryDelete(statePath);
                    TryDelete(partPath);
                    return false;
                }

                if (fatal != null) return GiveUp(partPath, statePath, totalSize, chunkBytes, completed, fatal);

                if (cts.IsCancellationRequested)
                {
                    lock (mapLock) SaveChunkMap(statePath, totalSize, chunkBytes, completed);
                    throw new OperationCanceledException();
                }

                for (int i = 0; i < chunkCount; i++)
                {
                    if (!completed[i]) return GiveUp(partPath, statePath, totalSize, chunkBytes, completed, new IOException("part of the file is missing."));
                }

                updateProgress();
                TryDelete(statePath);
                return true;
            }
            catch (AggregateException ex)
            {
                if (Volatile.Read(ref unsupportedRange) != 0)
                {
                    TryDelete(statePath);
                    TryDelete(partPath);
                    return false;
                }
                if (cts.IsCancellationRequested && fatal == null)
                {
                    lock (mapLock) SaveChunkMap(statePath, totalSize, chunkBytes, completed);
                    throw new OperationCanceledException("Download cancelled.", ex);
                }
                return GiveUp(partPath, statePath, totalSize, chunkBytes, completed, fatal ?? ex.GetBaseException());
            }
            finally
            {
                lock (cancelLock) { if (activeCancel == cts) activeCancel = null; }
                if (sync != null) sync["DownloadCancel"] = null;
                cts.Dispose();
            }
        }

        /// <summary>
        /// With nothing downloaded yet, this way doesn't work here, so curl gets a clean start. With gigabytes on the disk, the
        /// connection dropped: they stay, with the list of what's there, and the next try carries on from them.
        /// </summary>
        static bool GiveUp(string partPath, string statePath, long totalSize, int chunkBytes, bool[] completed, Exception why)
        {
            if (Array.IndexOf(completed, true) < 0)
            {
                TryDelete(statePath);
                TryDelete(partPath);
                return false;
            }
            SaveChunkMap(statePath, totalSize, chunkBytes, completed);
            throw new DownloadInterruptedException("The download stopped: " + why.Message + " Check the internet connection and click Install again. It carries on from where it was.", why);
        }

        static bool IsRefusal(Exception e) => e is WebException web && web.Response is HttpWebResponse answer && (int)answer.StatusCode >= 400;

        /// <summary>Takes this connection off the count, unless it's the last one.</summary>
        static bool LeaveIfOthers(ref int alive)
        {
            while (true)
            {
                int now = Volatile.Read(ref alive);
                if (now <= 1) return false;
                if (Interlocked.CompareExchange(ref alive, now - 1, now) == now) return true;
            }
        }

        static int ChooseChunkBytes(long totalSize, int connections)
        {
            long target = totalSize / Math.Max(1, connections * 4L);
            // Round to whole MiB between 8 MiB and 32 MiB to keep HTTP overhead low while still balancing workers.
            long mib = Math.Max(MinChunkBytes, Math.Min(MaxChunkBytes, ((target + (1L << 20) - 1) >> 20) << 20));
            return (int)mib;
        }

        static long ChunkLength(int idx, int chunkBytes, long totalSize)
        {
            long start = (long)idx * chunkBytes;
            return Math.Min(chunkBytes, totalSize - start);
        }

        static void SaveChunkMap(string path, long totalSize, int chunkBytes, bool[] completed)
        {
            try
            {
                var chars = new char[completed.Length];
                for (int i = 0; i < completed.Length; i++) chars[i] = completed[i] ? '1' : '0';
                File.WriteAllText(path, $"{totalSize}|{chunkBytes}|{new string(chars)}");
            }
            catch { }
        }

        static bool LoadChunkMap(string path, long expectedTotal, int expectedChunk, bool[] completed)
        {
            try
            {
                string[] parts = File.ReadAllText(path).Trim().Split('|');
                if (parts.Length != 3) return false;
                if (!long.TryParse(parts[0], out long total) || total != expectedTotal) return false;
                if (!int.TryParse(parts[1], out int chunk) || chunk != expectedChunk) return false;
                if (parts[2].Length != completed.Length) return false;
                for (int i = 0; i < completed.Length; i++) completed[i] = parts[2][i] == '1';
                return true;
            }
            catch { return false; }
        }

        static void TryDelete(string path)
        {
            try { if (File.Exists(path)) File.Delete(path); } catch { }
        }
    }
}
