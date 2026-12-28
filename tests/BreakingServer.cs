using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;

/// <summary>An HTTPS server on this PC that drops connections, goes away and turns people down, for testing downloads.</summary>
public sealed class BreakingServer : IDisposable
{
    readonly TcpListener listener = new TcpListener(IPAddress.Loopback, 0);
    readonly X509Certificate2 certificate;
    readonly byte[] content;
    volatile bool stopped;
    int open;

    public int CutAfter;              // body bytes each connection gets before it's dropped. 0 means it isn't
    public int MostAtOnce;            // answers 429 above this many
    public bool IgnoreRanges;         // answers 200 with the whole file
    public int DarkAfterRequests;     // from this request on, it's gone...
    public int DarkForMs;             // ...for this long
    public int AnswerWith;            // every request gets this status
    public int Requests, Refused;
    public long Sent;
    DateTime darkUntil = DateTime.MaxValue;

    public string Url { get { return "https://localhost:" + ((IPEndPoint)listener.LocalEndpoint).Port + "/file.iso"; } }
    public byte[] Content { get { return content; } }

    public BreakingServer(int size)
    {
        content = new byte[size];
        new Random(7).NextBytes(content);
        using (var key = RSA.Create())
        {
            key.KeySize = 2048;
            var request = new CertificateRequest("CN=localhost", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            using (var made = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1)))
                certificate = new X509Certificate2(made.Export(X509ContentType.Pfx, "x"), "x", X509KeyStorageFlags.Exportable);
        }
        // Only this server's own certificate, and only in the process the tests run in.
        ServicePointManager.ServerCertificateValidationCallback = (s, c, chain, errors) => errors == SslPolicyErrors.None || (c != null && c.GetCertHashString() == certificate.GetCertHashString());
        listener.Start();
        new Thread(Accept) { IsBackground = true }.Start();
    }

    void Accept()
    {
        while (!stopped)
        {
            TcpClient client;
            try { client = listener.AcceptTcpClient(); } catch { return; }
            new Thread(() => { try { using (client) Serve(client); } catch { } }) { IsBackground = true }.Start();
        }
    }

    bool Dark
    {
        get
        {
            if (DarkForMs == 0 || Requests < DarkAfterRequests) return false;
            if (darkUntil == DateTime.MaxValue) darkUntil = DateTime.UtcNow.AddMilliseconds(DarkForMs);
            return DateTime.UtcNow < darkUntil;
        }
    }

    void Serve(TcpClient client)
    {
        if (Dark) return;
        using (var tls = new SslStream(client.GetStream()))
        {
            tls.AuthenticateAsServer(certificate, false, SslProtocols.Tls12, false);
            while (!stopped)
            {
                string request = ReadRequest(tls);
                if (request == null || Dark) return;
                Interlocked.Increment(ref Requests);
                int now = Interlocked.Increment(ref open);
                try
                {
                    if (AnswerWith != 0) { Head(tls, AnswerWith + " No", 0, null); continue; }
                    if (MostAtOnce > 0 && now > MostAtOnce) { Interlocked.Increment(ref Refused); Head(tls, "429 Too Many Requests", 0, null); continue; }
                    int from = 0, to = content.Length - 1;
                    int at = request.IndexOf("bytes=", StringComparison.OrdinalIgnoreCase);
                    bool part = at >= 0 && !IgnoreRanges;
                    if (part)
                    {
                        string[] ends = request.Substring(at + 6, request.IndexOf('\r', at) - at - 6).Split('-');
                        from = int.Parse(ends[0]);
                        if (ends[1] != "") to = Math.Min(to, int.Parse(ends[1]));
                    }
                    int length = to - from + 1;
                    Head(tls, part ? "206 Partial Content" : "200 OK", length, part ? "bytes " + from + "-" + to + "/" + content.Length : null);
                    int give = CutAfter > 0 ? Math.Min(CutAfter, length) : length;
                    for (int done = 0; done < give; )
                    {
                        int n = Math.Min(64 * 1024, give - done);
                        tls.Write(content, from + done, n);
                        done += n;
                        Interlocked.Add(ref Sent, n);
                    }
                    tls.Flush();
                    if (give < length) return;
                }
                finally { Interlocked.Decrement(ref open); }
            }
        }
    }

    static void Head(Stream to, string status, int length, string range)
    {
        byte[] head = Encoding.ASCII.GetBytes("HTTP/1.1 " + status + "\r\nContent-Length: " + length + "\r\n" + (range == null ? "" : "Content-Range: " + range + "\r\n") + "\r\n");
        to.Write(head, 0, head.Length);
        to.Flush();
    }

    static string ReadRequest(Stream from)
    {
        var text = new StringBuilder();
        while (true)
        {
            int b = from.ReadByte();
            if (b < 0) return null;
            text.Append((char)b);
            if (b == '\n' && text.Length > 3 && text.ToString(text.Length - 4, 4) == "\r\n\r\n") return text.ToString();
        }
    }

    public void Dispose()
    {
        stopped = true;
        try { listener.Stop(); } catch { }
        ServicePointManager.ServerCertificateValidationCallback = null;
        certificate.Dispose();
    }
}
