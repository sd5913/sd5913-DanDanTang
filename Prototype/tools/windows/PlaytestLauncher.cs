using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Cache;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

internal static class PlaytestLauncher
{
    private const int Port = 5175;
    private const int ClientLimit = 32;
    private const int HeaderLimit = 32 * 1024;
    private const int ClientTimeoutMs = 5000;
    private const int BuildCheckTimeoutMs = 4000;
    private const int ProbeTimeoutMs = 1000;
    private const string AssetsPrefix = "/assets/";
    private const string PlainText = "text/plain; charset=utf-8";
    private static readonly string Authority = "127.0.0.1:" + Port.ToString(CultureInfo.InvariantCulture);
    private static readonly string Origin = "http://" + Authority;
    private static readonly string PlayUrl = Origin + "/";

    private sealed class SiteFile
    {
        internal readonly string ContentType;
        internal readonly byte[] Contents;

        internal SiteFile(string contentType, byte[] contents)
        {
            ContentType = contentType;
            Contents = contents;
        }
    }

    [DllImport("kernel32.dll")]
    private static extern uint GetConsoleProcessList([Out] uint[] processList, uint processCount);

    private static int Main(string[] args)
    {
        bool openBrowser = args.Length == 0;
        try
        {
            if (args.Length == 1 && args[0] == "--licenses")
            {
                Console.Write(Encoding.UTF8.GetString(ReadResource("notice.vite.txt")).TrimStart('\uFEFF'));
                return 0;
            }

            if (!openBrowser && (args.Length != 1 || args[0] != "--no-browser"))
            {
                Console.Error.WriteLine("Usage: Play ESTD.exe [--no-browser | --licenses]");
                return 1;
            }

            return Run(openBrowser);
        }
        catch (Exception error)
        {
            Console.Error.WriteLine("ESTD could not start. " + error.Message);
            if (openBrowser)
                PauseOnError();
            return 1;
        }
    }

    private static int Run(bool openBrowser)
    {
        SortedDictionary<string, SiteFile> files = LoadSite();
        var listener = new TcpListener(IPAddress.Loopback, Port) { ExclusiveAddressUse = true };

        try
        {
            try
            {
                listener.Start(ClientLimit);
            }
            catch (SocketException error)
            {
                if (error.SocketErrorCode != SocketError.AddressAlreadyInUse &&
                    error.SocketErrorCode != SocketError.AccessDenied)
                    throw;

                return ReuseRunningBuild(files, openBrowser);
            }

            Console.WriteLine("ESTD is running at " + PlayUrl);
            Console.WriteLine("Keep this window open while you play. Close it when finished.");
            if (openBrowser)
                ThreadPool.QueueUserWorkItem(delegate { OpenBrowser(); });

            Serve(listener, files);
            return 0;
        }
        finally
        {
            listener.Stop();
        }
    }

    private static SortedDictionary<string, SiteFile> LoadSite()
    {
        var files = new SortedDictionary<string, SiteFile>(StringComparer.Ordinal);
        foreach (string name in typeof(PlaytestLauncher).Assembly.GetManifestResourceNames())
        {
            if (!name.StartsWith("site/", StringComparison.Ordinal))
                continue;

            string path = name.Substring("site".Length);
            if (path != "/index.html" && !IsAssetPath(path))
                throw new InvalidDataException("Invalid packaged site path " + path + ".");

            string route = path == "/index.html" ? "/" : path;
            files.Add(route, new SiteFile(ContentTypeFor(path), ReadResource(name)));
        }

        if (!files.ContainsKey("/"))
            throw new InvalidDataException("The packaged index.html is missing.");

        return files;
    }

    private static bool IsAssetPath(string path)
    {
        return path.StartsWith(AssetsPrefix, StringComparison.Ordinal) &&
            path.Substring(AssetsPrefix.Length).Split('/').All(segment =>
                segment != "." && segment != ".." && Regex.IsMatch(segment, @"\A[A-Za-z0-9._-]+\z"));
    }

    private static byte[] ReadResource(string name)
    {
        using (Stream stream = typeof(PlaytestLauncher).Assembly.GetManifestResourceStream(name))
        {
            if (stream == null)
                throw new InvalidDataException("The packaged file " + name + " is missing.");

            using (var output = new MemoryStream())
            {
                stream.CopyTo(output);
                return output.ToArray();
            }
        }
    }

    private static string ContentTypeFor(string path)
    {
        switch (Path.GetExtension(path).ToLowerInvariant())
        {
            case ".html": return "text/html; charset=utf-8";
            case ".js":
            case ".mjs": return "text/javascript; charset=utf-8";
            case ".css": return "text/css; charset=utf-8";
            case ".json":
            case ".map": return "application/json; charset=utf-8";
            case ".png": return "image/png";
            case ".jpg":
            case ".jpeg": return "image/jpeg";
            case ".webp": return "image/webp";
            case ".gif": return "image/gif";
            case ".svg": return "image/svg+xml";
            case ".ico": return "image/x-icon";
            case ".woff": return "font/woff";
            case ".woff2": return "font/woff2";
            case ".ogg": return "audio/ogg";
            case ".mp3": return "audio/mpeg";
            case ".wav": return "audio/wav";
            case ".wasm": return "application/wasm";
            case ".txt": return PlainText;
            default: return "application/octet-stream";
        }
    }

    private static void Serve(TcpListener listener, SortedDictionary<string, SiteFile> files)
    {
        var slots = new SemaphoreSlim(ClientLimit);
        while (true)
        {
            TcpClient client = listener.AcceptTcpClient();
            if (!slots.Wait(0))
            {
                client.Close();
                continue;
            }

            if (!ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    ServeClient(client, files);
                }
                finally
                {
                    slots.Release();
                }
            }))
            {
                client.Close();
                slots.Release();
            }
        }
    }

    private static void ServeClient(TcpClient client, SortedDictionary<string, SiteFile> files)
    {
        using (client)
        {
            try
            {
                client.NoDelay = true;
                NetworkStream stream = client.GetStream();
                stream.WriteTimeout = ClientTimeoutMs;
                string headers = ReadHeaders(stream);
                if (headers != null)
                    Respond(stream, headers, files);
            }
            catch (IOException)
            {
                // Browsers may close idle connections or cancel requests.
            }
            catch (SocketException)
            {
                // A client can disconnect before the stream is opened.
            }
            catch (InvalidOperationException)
            {
                // TcpClient.GetStream can fail after a disconnect.
            }
        }
    }

    private static string ReadHeaders(NetworkStream stream)
    {
        byte[] buffer = new byte[HeaderLimit];
        var deadline = Stopwatch.StartNew();
        int length = 0;
        while (length < buffer.Length)
        {
            long remaining = ClientTimeoutMs - deadline.ElapsedMilliseconds;
            if (remaining <= 0)
                break;

            stream.ReadTimeout = (int)remaining;
            int count = stream.Read(buffer, length, buffer.Length - length);
            if (count == 0)
                break;

            // Inspect new bytes for the end of the HTTP header block.
            int end = length + count;
            for (int index = Math.Max(3, length); index < end; index++)
            {
                if (buffer[index - 3] == '\r' && buffer[index - 2] == '\n' &&
                    buffer[index - 1] == '\r' && buffer[index] == '\n')
                    return Encoding.UTF8.GetString(buffer, 0, index - 3);
            }

            length = end;
        }

        return null;
    }

    private static void Respond(Stream stream, string headers, SortedDictionary<string, SiteFile> files)
    {
        string[] lines = headers.Split(new[] { "\r\n" }, StringSplitOptions.None);
        string[] request = lines[0].Split(' ');
        bool headOnly = request[0] == "HEAD";
        if (request.Length != 3 || request[1].Length == 0 || request[1][0] != '/' ||
            (request[2] != "HTTP/1.1" && request[2] != "HTTP/1.0") ||
            !HasPlaytestHost(lines, request[2] == "HTTP/1.1"))
        {
            SendResponse(stream, "400 Bad Request", PlainText, Encoding.UTF8.GetBytes("Bad request.\n"), headOnly);
            return;
        }

        if (!headOnly && request[0] != "GET")
        {
            SendResponse(stream, "405 Method Not Allowed", PlainText,
                Encoding.UTF8.GetBytes("Use GET or HEAD.\n"), false, "Allow: GET, HEAD\r\n");
            return;
        }

        string path = request[1];
        int queryStart = path.IndexOf('?');
        if (queryStart >= 0)
            path = path.Substring(0, queryStart);
        if (path == "/index.html")
            path = "/";

        SiteFile file;
        if (files.TryGetValue(path, out file))
            SendResponse(stream, "200 OK", file.ContentType, file.Contents, headOnly);
        else
            SendResponse(stream, "404 Not Found", PlainText, Encoding.UTF8.GetBytes("File not found.\n"), headOnly);
    }

    private static bool HasPlaytestHost(string[] lines, bool hostRequired)
    {
        string host = null;
        for (int index = 1; index < lines.Length; index++)
        {
            string line = lines[index];
            int separator = line.IndexOf(':');
            if (separator <= 0 || char.IsWhiteSpace(line[0]))
                return false;

            if (!line.Substring(0, separator).Equals("Host", StringComparison.OrdinalIgnoreCase))
                continue;

            if (host != null)
                return false;

            host = line.Substring(separator + 1).Trim();
        }

        return host == Authority || (host == null && !hostRequired);
    }

    private static void SendResponse(Stream stream, string status, string contentType, byte[] contents,
        bool headOnly, string extraHeaders = "")
    {
        byte[] headers = Encoding.ASCII.GetBytes(
            "HTTP/1.1 " + status + "\r\n" +
            "Date: " + DateTime.UtcNow.ToString("R", CultureInfo.InvariantCulture) + "\r\n" +
            "Content-Type: " + contentType + "\r\n" +
            "Content-Length: " + contents.Length.ToString(CultureInfo.InvariantCulture) + "\r\n" +
            "Cache-Control: no-store\r\n" +
            "X-Content-Type-Options: nosniff\r\n" +
            "Connection: close\r\n" + extraHeaders + "\r\n");

        stream.Write(headers, 0, headers.Length);
        if (!headOnly)
            stream.Write(contents, 0, contents.Length);
    }

    private static int ReuseRunningBuild(SortedDictionary<string, SiteFile> files, bool openBrowser)
    {
        Console.WriteLine("Checking the existing service at " + PlayUrl);
        var deadline = Stopwatch.StartNew();
        using (SHA256 hash = SHA256.Create())
        {
            foreach (KeyValuePair<string, SiteFile> entry in files)
            {
                string problem;
                if (MatchesRunningFile(entry.Key, entry.Value, deadline, hash, out problem))
                    continue;

                Console.Error.WriteLine("Port " + Port + " is unavailable. " + problem);
                Console.Error.WriteLine("Close the app or terminal using port " + Port + ", then launch Play ESTD.exe again.");
                if (openBrowser)
                    PauseOnError();
                return 1;
            }
        }

        Console.WriteLine("The same ESTD build is already running at " + PlayUrl);
        if (openBrowser && !OpenBrowser())
        {
            PauseOnError();
            return 1;
        }

        return 0;
    }

    private static bool MatchesRunningFile(string path, SiteFile file, Stopwatch deadline, SHA256 hash,
        out string problem)
    {
        problem = "The build check timed out while reading " + path + ".";
        while (deadline.ElapsedMilliseconds < BuildCheckTimeoutMs)
        {
            int timeout = (int)Math.Min(ProbeTimeoutMs, BuildCheckTimeoutMs - deadline.ElapsedMilliseconds);
            if (timeout <= 0)
                break;

            var request = (HttpWebRequest)WebRequest.Create(Origin + path);
            request.Method = "GET";
            request.Proxy = null;
            request.AllowAutoRedirect = false;
            request.UseDefaultCredentials = false;
            request.KeepAlive = false;
            request.CachePolicy = new RequestCachePolicy(RequestCacheLevel.BypassCache);
            request.Headers[HttpRequestHeader.AcceptEncoding] = "identity";
            request.Timeout = timeout;
            request.ReadWriteTimeout = timeout;

            // Bound the whole request, including responses sent in small pieces.
            using (var timer = new Timer(delegate { request.Abort(); }, null, timeout, Timeout.Infinite))
            {
                try
                {
                    using (var response = (HttpWebResponse)request.GetResponse())
                    {
                        if (response.StatusCode != HttpStatusCode.OK)
                        {
                            problem = path + " returned HTTP " + (int)response.StatusCode + ".";
                            return false;
                        }

                        if (!HasCompatibleContentType(file.ContentType, response.ContentType))
                        {
                            problem = path + " returned an unexpected content type.";
                            return false;
                        }

                        if (HasExpectedContents(response, file.Contents, hash))
                            return true;

                        problem = path + " did not match the packaged build.";
                        return false;
                    }
                }
                catch (WebException error)
                {
                    using (var response = error.Response as HttpWebResponse)
                    {
                        if (response != null && response.StatusCode != HttpStatusCode.ServiceUnavailable)
                        {
                            problem = path + " returned HTTP " + (int)response.StatusCode + ".";
                            return false;
                        }
                    }
                }
                catch (IOException)
                {
                    // Retry briefly if a just-started server drops the connection.
                }
            }

            long remaining = BuildCheckTimeoutMs - deadline.ElapsedMilliseconds;
            if (remaining > 0)
                Thread.Sleep((int)Math.Min(120, remaining));
        }

        return false;
    }

    private static bool HasCompatibleContentType(string expected, string received)
    {
        string expectedMediaType = expected.Split(';')[0];
        if (expectedMediaType != "text/html" && expectedMediaType != "text/javascript" && expectedMediaType != "text/css")
            return true;

        string receivedMediaType = (received ?? string.Empty).Split(';')[0].Trim();
        return receivedMediaType.Equals(expectedMediaType, StringComparison.OrdinalIgnoreCase) ||
            (expectedMediaType == "text/javascript" &&
                receivedMediaType.Equals("application/javascript", StringComparison.OrdinalIgnoreCase));
    }

    private static bool HasExpectedContents(HttpWebResponse response, byte[] contents, SHA256 hash)
    {
        if (response.ContentLength >= 0 && response.ContentLength != contents.Length)
            return false;

        var received = new byte[contents.Length];
        using (Stream stream = response.GetResponseStream())
        {
            int offset = 0;
            while (offset < received.Length)
            {
                int count = stream.Read(received, offset, received.Length - offset);
                if (count == 0)
                    return false;
                offset += count;
            }

            return stream.ReadByte() == -1 && hash.ComputeHash(received).SequenceEqual(hash.ComputeHash(contents));
        }
    }

    private static bool OpenBrowser()
    {
        try
        {
            using (Process.Start(new ProcessStartInfo(PlayUrl) { UseShellExecute = true }))
            {
                // The browser can reuse an existing process.
            }
            return true;
        }
        catch (Exception)
        {
            Console.Error.WriteLine("The default browser did not open. Open " + PlayUrl + " in your browser.");
            return false;
        }
    }

    private static void PauseOnError()
    {
        if (!Console.IsInputRedirected && !Console.IsErrorRedirected && GetConsoleProcessList(new uint[1], 1) == 1)
        {
            Console.Error.WriteLine("Press any key to close this window.");
            Console.ReadKey(true);
        }
    }
}
