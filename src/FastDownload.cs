using System;
using System.Collections;
using System.Collections.Concurrent;
using System.Globalization;
using System.IO;
using System.Net;
using System.Text;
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
        const int MaxFinalAnswers = 4;
        const int QuietMs = 15000;
        const int SaveEveryMs = 10000;

        /// <summary>How long nothing at all may arrive before the download stops. Long enough for a router to restart.</summary>
        public static int PatienceMs = 240000;

        /// <summary>What last went wrong, for hop's log.</summary>
        public static volatile string LastProblem;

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
        /// Downloads a file over multiple parallel HTTPS range connections. A connection that drops carries on from the byte it
        /// got to, for as long as anything at all still arrives now and then.
        /// Returns true on complete success, false if this way doesn't work here (so the caller should fall back to curl.exe).
        /// Throws OperationCanceledException on cancel, and DownloadInterruptedException with everything received kept.
        /// </summary>
        public static bool Download(string url, string partPath, long totalSize, string displayName, Hashtable sync, int connections = DefaultConnections)
        {
            LastProblem = null;
            if (totalSize < MinParallelBytes) return false;
            EnsureHttps(new Uri(url));

            if (ServicePointManager.DefaultConnectionLimit < connections + 4)
                ServicePointManager.DefaultConnectionLimit = connections + 4;
            ServicePointManager.Expect100Continue = false;

            string statePath = partPath + ".chunks";
            ChunkMap map;
            if (File.Exists(partPath))
            {
                // A partial file without our chunk map belongs to curl's sequential resume; don't overwrite it.
                map = ChunkMap.Load(statePath, totalSize);
                if (map == null || new FileInfo(partPath).Length != totalSize) return false;
            }
            else
            {
                TryDelete(statePath);
                // Pre-allocate the target size once (non-sparse on NTFS) so parallel writes don't race on EOF.
                using (var create = new FileStream(partPath, FileMode.Create, FileAccess.Write, FileShare.ReadWrite))
                    create.SetLength(totalSize);
                map = new ChunkMap(totalSize, ChooseChunkBytes(totalSize, connections));
                map.Save(statePath);
            }

            var queue = new ConcurrentQueue<int>();
            for (int i = 0; i < map.Count; i++)
                if (!map.IsComplete(i)) queue.Enqueue(i);

            if (queue.IsEmpty)
            {
                TryDelete(statePath);
                return true;
            }

            var cts = new CancellationTokenSource();
            lock (cancelLock) activeCancel = cts;
            if (sync != null) sync["DownloadCancel"] = cts;

            long bytesDone = map.BytesDone();
            int unsupportedRange = 0;
            Exception fatal = null;
            object saveLock = new object();
            var clock = System.Diagnostics.Stopwatch.StartNew();
            long lastByteAt = 0;

            Action updateProgress = () =>
            {
                if (sync == null) return;
                long done = Math.Min(totalSize, Interlocked.Read(ref bytesDone));
                bool quiet = clock.ElapsedMilliseconds - Interlocked.Read(ref lastByteAt) > QuietMs;
                sync["Bytes"] = done;
                sync["TotalBytes"] = totalSize;
                sync["Percent"] = (int)Math.Min(100, 100.0 * done / totalSize);
                string far = totalSize < (1L << 30)
                    ? string.Format("{0:N0} of {1:N0} MB", done / (1024.0 * 1024.0), totalSize / (1024.0 * 1024.0))
                    : string.Format("{0:N1} of {1:N1} GB", done / (1024.0 * 1024.0 * 1024.0), totalSize / (1024.0 * 1024.0 * 1024.0));
                sync["Status"] = quiet
                    ? string.Format("Waiting for the internet connection... {0} so far", far)
                    : string.Format("Downloading {0}... {1}", displayName, far);
            };

            // What's on the disk is flushed before the list says it's there, so a PC that loses power doesn't trust what it never wrote.
            Action save = () =>
            {
                if (!Monitor.TryEnter(saveLock)) return;
                try
                {
                    string text = map.ToText();
                    using (var file = new FileStream(partPath, FileMode.Open, FileAccess.Write, FileShare.ReadWrite)) file.Flush(true);
                    ChunkMap.Write(statePath, text);
                }
                catch { }
                finally { Monitor.Exit(saveLock); }
            };

            try
            {
                updateProgress();
                using (new Timer(_ => updateProgress(), null, 200, 200))
                using (new Timer(_ => save(), null, SaveEveryMs, SaveEveryMs))
                {
                    int workerCount = Math.Min(connections, Math.Max(1, queue.Count));
                    int alive = workerCount;
                    var tasks = new Task[workerCount];
                    Action work = () =>
                    {
                        var buffer = new byte[ReadBufferBytes];
                        // No buffer of its own: what the map counts has to have left this process.
                        using (var fs = new FileStream(partPath, FileMode.Open, FileAccess.Write, FileShare.ReadWrite, 1))
                        {
                            while (!cts.IsCancellationRequested && queue.TryDequeue(out int idx))
                            {
                                long start = map.Start(idx);
                                long len = map.Length(idx);
                                int failures = 0;
                                while (map.Done(idx) < len)
                                {
                                    if (cts.IsCancellationRequested) return;
                                    long before = map.Done(idx);
                                    Exception problem;
                                    try
                                    {
                                        using (var resp = SendHttps(url, "GET", start + before, start + len - 1, cts.Token, out HttpWebRequest sent))
                                        // So that Cancel doesn't wait for a server that has gone quiet.
                                        using (cts.Token.Register(() => { try { sent.Abort(); } catch { } }))
                                        {
                                            if (!IsPartFrom(resp, start + before))
                                            {
                                                // Closing it would read the whole file first.
                                                sent.Abort();
                                                // Parts have come from here already, so this is the server having a bad moment.
                                                if (Interlocked.Read(ref bytesDone) > 0) throw new IOException("The server sent something else than was asked for.");
                                                Interlocked.Exchange(ref unsupportedRange, 1);
                                                cts.Cancel();
                                                return;
                                            }
                                            fs.Seek(start + before, SeekOrigin.Begin);
                                            using (var net = resp.GetResponseStream())
                                            {
                                                while (map.Done(idx) < len)
                                                {
                                                    cts.Token.ThrowIfCancellationRequested();
                                                    int read = net.Read(buffer, 0, (int)Math.Min(buffer.Length, len - map.Done(idx)));
                                                    if (read == 0) break;
                                                    try { fs.Write(buffer, 0, read); }
                                                    catch (Exception ex) { throw new DiskWriteException(ex); }
                                                    map.Add(idx, read);
                                                    Interlocked.Add(ref bytesDone, read);
                                                    Interlocked.Exchange(ref lastByteAt, clock.ElapsedMilliseconds);
                                                }
                                            }
                                        }
                                        if (map.Done(idx) >= len) break;
                                        problem = new IOException("The connection closed early.");
                                    }
                                    catch (OperationCanceledException) { throw; }
                                    catch (Exception ex)
                                    {
                                        if (cts.IsCancellationRequested) return;
                                        problem = ex;
                                    }

                                    LastProblem = problem.Message;
                                    failures = map.Done(idx) > before ? 1 : failures + 1;
                                    // The server objects to this many at once. The others carry on, and take this part later, from where it got to.
                                    if (IsRefusal(problem) && LeaveIfOthers(ref alive))
                                    {
                                        queue.Enqueue(idx);
                                        return;
                                    }
                                    long quietFor = clock.ElapsedMilliseconds - Interlocked.Read(ref lastByteAt);
                                    // Nothing has ever come this way: curl gets its turn soon. Otherwise a router gets the time to restart.
                                    int patience = Interlocked.Read(ref bytesDone) > 0 ? PatienceMs : PatienceMs / 4;
                                    if (problem is DiskWriteException || quietFor >= patience || (IsFinal(problem) && failures >= MaxFinalAnswers))
                                    {
                                        Interlocked.CompareExchange(ref fatal, problem, null);
                                        cts.Cancel();
                                        return;
                                    }
                                    cts.Token.WaitHandle.WaitOne(Math.Min(5000, failures * 1000));
                                }
                            }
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

                return Finish(partPath, statePath, map, unsupportedRange != 0, cts.IsCancellationRequested, fatal, null, saveLock, updateProgress);
            }
            catch (AggregateException ex)
            {
                return Finish(partPath, statePath, map, unsupportedRange != 0, cts.IsCancellationRequested, fatal, ex, saveLock, updateProgress);
            }
            finally
            {
                lock (cancelLock) { if (activeCancel == cts) activeCancel = null; }
                if (sync != null) sync["DownloadCancel"] = null;
                cts.Dispose();
            }
        }

        /// <summary>
        /// With nothing downloaded yet, this way doesn't work here, so curl gets a clean start. With anything on the disk, it stays,
        /// with the list of what's there, and the next try carries on from it.
        /// </summary>
        static bool Finish(string partPath, string statePath, ChunkMap map, bool unsupported, bool cancelled, Exception fatal, AggregateException thrown, object saveLock, Action updateProgress)
        {
            // A save that a timer started may still be running, and would put the list back after it's deleted.
            lock (saveLock)
            {
                if (unsupported)
                {
                    TryDelete(statePath);
                    TryDelete(partPath);
                    return false;
                }
                if (fatal == null && thrown == null && !cancelled && map.AllComplete())
                {
                    updateProgress();
                    TryDelete(statePath);
                    return true;
                }
                if (cancelled && fatal == null)
                {
                    map.Save(statePath);
                    throw new OperationCanceledException("Download cancelled.", thrown);
                }
                Exception why = fatal ?? thrown?.GetBaseException() ?? new IOException("part of the file is missing.");
                LastProblem = why.Message;
                if (map.BytesDone() == 0 && !(why is DiskWriteException))
                {
                    TryDelete(statePath);
                    TryDelete(partPath);
                    return false;
                }
                map.Save(statePath);
                throw new DownloadInterruptedException(why is DiskWriteException
                    ? "The download couldn't be saved: " + why.Message + " Check the drive has free space and click Install again. It carries on from where it was."
                    : "The download stopped: " + why.Message + " Check the internet connection and click Install again. It carries on from where it was.", why);
            }
        }

        /// <summary>The drive, not the internet, is what failed. Trying again over the network wouldn't help.</summary>
        sealed class DiskWriteException : IOException
        {
            public DiskWriteException(Exception inner) : base(inner.Message, inner) { }
        }

        /// <summary>Whether this is the part that was asked for, and not the whole file or a page about something else.</summary>
        static bool IsPartFrom(HttpWebResponse resp, long from) =>
            resp.StatusCode == HttpStatusCode.PartialContent &&
            (resp.Headers["Content-Range"] ?? "").Replace(" ", "").StartsWith("bytes" + from + "-", StringComparison.OrdinalIgnoreCase);

        /// <summary>An answer that asking again won't change, such as "not found". "Too busy" and "too many at once" do pass.</summary>
        static bool IsFinal(Exception e)
        {
            if (!IsRefusal(e)) return false;
            int code = (int)((HttpWebResponse)((WebException)e).Response).StatusCode;
            return code < 500 && code != 408 && code != 429;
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

        /// <summary>How far each part of the file has got. Kept next to the download, so another try, or another day, carries on from it.</summary>
        sealed class ChunkMap
        {
            readonly long total;
            readonly int chunkBytes;
            readonly long[] done;

            public ChunkMap(long totalSize, int chunk)
            {
                total = totalSize;
                chunkBytes = chunk;
                done = new long[(int)((totalSize + chunk - 1) / chunk)];
            }

            public int Count => done.Length;
            public long Start(int i) => (long)i * chunkBytes;
            public long Length(int i) => Math.Min(chunkBytes, total - Start(i));
            public long Done(int i) => Interlocked.Read(ref done[i]);
            public void Add(int i, long bytes) => Interlocked.Add(ref done[i], bytes);
            public bool IsComplete(int i) => Done(i) >= Length(i);

            public bool AllComplete()
            {
                for (int i = 0; i < done.Length; i++) if (!IsComplete(i)) return false;
                return true;
            }

            public long BytesDone()
            {
                long sum = 0;
                for (int i = 0; i < done.Length; i++) sum += Done(i);
                return sum;
            }

            public string ToText()
            {
                var parts = new string[done.Length];
                for (int i = 0; i < done.Length; i++) parts[i] = Done(i).ToString(CultureInfo.InvariantCulture);
                return total.ToString(CultureInfo.InvariantCulture) + "|" + chunkBytes.ToString(CultureInfo.InvariantCulture) + "|" + string.Join(",", parts);
            }

            public void Save(string path)
            {
                try { Write(path, ToText()); } catch { }
            }

            /// <summary>Written beside it first: a list cut off halfway would cost everything downloaded.</summary>
            public static void Write(string path, string text)
            {
                string temp = path + ".new";
                using (var file = new FileStream(temp, FileMode.Create, FileAccess.Write))
                {
                    byte[] bytes = Encoding.ASCII.GetBytes(text);
                    file.Write(bytes, 0, bytes.Length);
                    file.Flush(true);
                }
                if (File.Exists(path)) File.Replace(temp, path, null);
                else File.Move(temp, path);
            }

            /// <summary>Null when it isn't about this file, or can't be read.</summary>
            public static ChunkMap Load(string path, long expectedTotal)
            {
                try
                {
                    string[] parts = File.ReadAllText(path).Trim().Split('|');
                    if (parts.Length != 3 || !long.TryParse(parts[0], out long total) || total != expectedTotal) return null;
                    if (!int.TryParse(parts[1], out int chunk) || chunk < (1 << 20) || chunk > MaxChunkBytes) return null;
                    var map = new ChunkMap(total, chunk);
                    // hop 0.3.9 wrote a 1 or a 0 for each part: all there, or not.
                    bool old = parts[2].IndexOf(',') < 0 && parts[2].Length == map.Count && parts[2].Trim('0', '1').Length == 0;
                    string[] each = old ? null : parts[2].Split(',');
                    if (!old && each.Length != map.Count) return null;
                    for (int i = 0; i < map.Count; i++)
                    {
                        long got = 0;
                        if (old) got = parts[2][i] == '1' ? map.Length(i) : 0;
                        else if (!long.TryParse(each[i], out got) || got < 0 || got > map.Length(i)) return null;
                        map.done[i] = got;
                    }
                    return map;
                }
                catch { return null; }
            }
        }

        static void TryDelete(string path)
        {
            try { if (File.Exists(path)) File.Delete(path); } catch { }
        }
    }
}
