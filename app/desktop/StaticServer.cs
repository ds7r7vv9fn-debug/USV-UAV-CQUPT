using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

// An embedded read-only site. Never map the request to the filesystem or a proxy.
internal sealed class StaticServer : IDisposable
{
    public const string Home = "http://127.0.0.1:17874/";
    private readonly TcpListener listener;
    private string host;

    public StaticServer() : this(new Uri(Home).Port) { }
    private StaticServer(int port)
    {
        listener = new TcpListener(IPAddress.Loopback, port);
    }
    private readonly SemaphoreSlim slots = new SemaphoreSlim(16);
    private volatile bool stopping;

    private static readonly HashSet<string> Routes = new HashSet<string>(StringComparer.Ordinal) {
        "", "login", "devices", "situation", "missions", "vision", "visual-sensors", "radar",
        "ground-station", "situational-awareness", "signal-heatmap", "monitoring", "virtual-fleet", "asr"
    };
    private static readonly Dictionary<string, string> Types = new Dictionary<string, string> {
        { ".html", "text/html; charset=utf-8" }, { ".js", "application/javascript; charset=utf-8" },
        { ".css", "text/css; charset=utf-8" }, { ".json", "application/json; charset=utf-8" },
        { ".wasm", "application/wasm" }, { ".data", "application/octet-stream" },
        { ".jpg", "image/jpeg" }, { ".png", "image/png" }, { ".svg", "image/svg+xml" },
        { ".ico", "image/x-icon" }, { ".woff", "font/woff" }, { ".woff2", "font/woff2" }
    };

    public void Start()
    {
        listener.ExclusiveAddressUse = true;
        listener.Start();
        host = listener.LocalEndpoint.ToString();
        new Thread(Accept) { IsBackground = true, Name = "Local UI" }.Start();
    }

    public void Dispose()
    {
        stopping = true;
        listener.Stop();
    }

    // A bounded, foreground package check. No browser, tray, user profile, or external host.
    public static int SelfTest()
    {
        try
        {
            // The current viewer can stay open. The test always owns its own
            // random loopback port, with the same Host validation as production.
            using (var server = new StaticServer(0))
            {
                server.Start();
                if (!server.Probe("", 200, "text/html")) return 2;
                if (!server.Probe("ground-station", 200, "text/html")) return 3;
                if (!server.Probe("ground-station/gaode-local/manifest.json", 200, "application/json")) return 4;
                if (!server.Probe("unity-overview-test/Build/WebGLBridgeTest.wasm", 200, "application/wasm")) return 5;
                if (!server.Probe("unity-virtual-fleet/Build/unity-virtual-fleet.data", 200, "application/octet-stream")) return 6;
                if (!server.Probe("missing.txt", 404, "text/plain")) return 7;
                if (!server.Probe("api/auth/me", 404, "text/plain")) return 8;
                if (!server.Probe("index.html", 405, "text/plain", "POST")) return 9;
            }
            return 0;
        }
        catch (Exception) { return 1; }
    }

    private bool Probe(string path, int code, string mime, string method = "GET")
    {
        var request = (HttpWebRequest)WebRequest.Create("http://" + host + "/" + path);
        request.Proxy = null;
        request.Method = method;
        request.Timeout = 5000;
        request.ReadWriteTimeout = 5000;
        request.AllowAutoRedirect = false;
        if (method == "POST") request.ContentLength = 0;
        HttpWebResponse response;
        try { response = (HttpWebResponse)request.GetResponse(); }
        catch (WebException e) { response = (HttpWebResponse)e.Response; }
        if (response == null) return false;
        using (response)
        {
            if ((int)response.StatusCode != code || !response.ContentType.StartsWith(mime)) return false;
            using (var body = response.GetResponseStream())
            {
                long size = 0;
                var chunk = new byte[65536];
                int count;
                while ((count = body.Read(chunk, 0, chunk.Length)) != 0) size += count;
                return size == response.ContentLength && (code != 200 || size > 0);
            }
        }
    }

    private void Accept()
    {
        while (!stopping)
        {
            try
            {
                slots.Wait();
                var client = listener.AcceptTcpClient();
                ThreadPool.QueueUserWorkItem(delegate {
                    try
                    {
                        using (client)
                        {
                            client.ReceiveTimeout = 4000;
                            client.SendTimeout = 15000;
                            using (var stream = client.GetStream()) Serve(stream);
                        }
                    }
                    catch (IOException) { /* A tab was closed or the request timed out. */ }
                    catch (SocketException) { }
                    finally { slots.Release(); }
                });
            }
            catch (SocketException) { if (!stopping) slots.Release(); }
            catch (ObjectDisposedException) { return; }
        }
    }

    private static void Respond(Stream output, string status, string mime = "text/plain", long length = 0)
    {
        const string maps = "https://*.is.autonavi.com https://tiles.maps.eox.at https://tile.openstreetmap.org";
        var header = "HTTP/1.1 " + status + "\r\nContent-Type: " + mime +
            "\r\nContent-Length: " + length + "\r\nConnection: close\r\nCache-Control: no-store\r\n" +
            "X-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\n" +
            "Cross-Origin-Resource-Policy: same-origin\r\n" +
            "Content-Security-Policy: base-uri 'none'; object-src 'none'; frame-ancestors 'self'; " +
            "connect-src 'self' blob: data: " + maps + "; img-src 'self' blob: data: " + maps +
            "; frame-src 'self' https://www.amap.com\r\n\r\n";
        byte[] bytes = Encoding.ASCII.GetBytes(header);
        output.Write(bytes, 0, bytes.Length);
    }

    private void Serve(NetworkStream stream)
    {
        // Cap the request before parsing. There is no keep-alive, body or upload handling.
        var buffer = new byte[16384];
        int used = 0, boundary = -1;
        while (used < buffer.Length)
        {
            int count = stream.Read(buffer, used, buffer.Length - used);
            if (count <= 0) return;
            int start = Math.Max(0, used - 3);
            used += count;
            for (int i = start; i <= used - 4; ++i)
                if (buffer[i] == 13 && buffer[i+1] == 10 && buffer[i+2] == 13 && buffer[i+3] == 10)
                { boundary = i; break; }
            if (boundary >= 0) break;
        }
        if (boundary < 0) { Respond(stream, "431 Request Header Fields Too Large"); return; }
        string[] lines = Encoding.ASCII.GetString(buffer, 0, boundary).Split(new[] { "\r\n" }, StringSplitOptions.None);
        string[] request = lines[0].Split(' ');
        if (request.Length != 3) { Respond(stream, "400 Bad Request"); return; }
        int hosts = 0;
        for (int i = 1; i < lines.Length; i++)
        {
            if (!lines[i].StartsWith("Host:", StringComparison.OrdinalIgnoreCase)) continue;
            if (lines[i].Substring(5).Trim() != host) { Respond(stream, "403 Forbidden"); return; }
            hosts++;
        }
        if (hosts != 1) { Respond(stream, "400 Bad Request"); return; }
        if (request[0] != "GET" && request[0] != "HEAD") { Respond(stream, "405 Method Not Allowed"); return; }
        string path = request[1].Split('?')[0];
        if (!Regex.IsMatch(path, @"^/[A-Za-z0-9_./-]*$") || path.Contains("..") || path.Contains("//"))
        { Respond(stream, "400 Bad Request"); return; }
        string name = path.Substring(1).TrimEnd('/');
        if (Routes.Contains(name) || Regex.IsMatch(name, @"^missions/[^/]+/runs/[^/]+$")) name = "index.html";
        string mime;
        if (!Types.TryGetValue(Path.GetExtension(name), out mime)) { Respond(stream, "404 Not Found"); return; }

        // Independent streams keep parallel map and Unity loads thread-safe and bounded in memory.
        using (var data = Assembly.GetExecutingAssembly().GetManifestResourceStream("web.zip"))
        using (var zip = new ZipArchive(data, ZipArchiveMode.Read))
        {
            var entry = zip.GetEntry(name);
            if (entry == null) { Respond(stream, "404 Not Found"); return; }
            Respond(stream, "200 OK", mime, entry.Length);
            if (request[0] == "GET")
                using (var input = entry.Open()) input.CopyTo(stream);
        }
    }
}
