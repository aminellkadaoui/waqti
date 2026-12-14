using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using Avalonia.Media.Imaging;
using Avalonia.Threading;
using Waqti.Core;

namespace Waqti.App.Platform;

/// <summary>Program icons (from the .exe) and website logos (favicons, fetched from each site — the same icon its
/// browser tab shows), cached on disk in icons\ and favicons\. No third-party icon service.</summary>
internal static class Icons
{
    private static readonly ConcurrentDictionary<string, Bitmap?> Memory = new();
    private static readonly ConcurrentDictionary<string, Task<Bitmap?>> Pending = new();
    private static readonly HttpClient Http = CreateHttp();
    private static Dictionary<string, string> _exePaths = LoadPaths();

    private static HttpClient CreateHttp()
    {
        var h = new HttpClient { Timeout = TimeSpan.FromSeconds(10) };
        h.DefaultRequestHeaders.UserAgent.ParseAdd("Mozilla/5.0 (Windows NT 10.0; Win64; x64)");
        return h;
    }

    private static string PathsFile => Paths.File("app-paths.json");

    private static Dictionary<string, string> LoadPaths()
    {
        try { return JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(PathsFile)) ?? new(); }
        catch { return new(); }
    }

    /// <summary>Remembers where a program lives, so its icon shows in history after it closed.</summary>
    public static void RememberExe(string exeName, string fullPath)
    {
        lock (_exePaths)
        {
            if (_exePaths.TryGetValue(exeName, out var p) && p == fullPath) return;
            _exePaths[exeName] = fullPath;
            try { Paths.WriteAtomic(PathsFile, JsonSerializer.Serialize(_exePaths)); } catch { }
        }
    }

    public static string? ExePath(string exeName) { lock (_exePaths) return _exePaths.TryGetValue(exeName, out var p) ? p : null; }

    /// <summary>Icon of a program, by its file name ("chrome.exe"). Null when unknown (the caller shows a glyph).</summary>
    public static Task<Bitmap?> App(string exeName) => Get("app:" + exeName, () => LoadAppIcon(exeName));

    public static Task<Bitmap?> Site(string domain) => Get("site:" + domain, () => LoadFavicon(domain));

    private static Task<Bitmap?> Get(string key, Func<Task<Bitmap?>> load)
    {
        if (Memory.TryGetValue(key, out var b)) return Task.FromResult(b);
        return Pending.GetOrAdd(key, _ => Task.Run(async () =>
        {
            Bitmap? bmp = null;
            try { bmp = await load(); } catch { }
            Memory[key] = bmp;
            return bmp;
        }));
    }

    private static string Safe(string s) => Regex.Replace(s, @"[^a-zA-Z0-9._-]", "_");

    private static Task<Bitmap?> LoadAppIcon(string exeName)
    {
        var cache = Paths.File(Path.Combine("icons", Safe(exeName) + ".png"));
        if (File.Exists(cache)) return Task.FromResult<Bitmap?>(new Bitmap(cache));
#if WINDOWS
        var path = ExePath(exeName);
        if (path == null || !File.Exists(path)) return Task.FromResult<Bitmap?>(null);
        var png = ExtractPng(path);
        if (png == null) return Task.FromResult<Bitmap?>(null);
        Directory.CreateDirectory(Path.GetDirectoryName(cache)!);
        File.WriteAllBytes(cache, png);
        return Task.FromResult<Bitmap?>(new Bitmap(new MemoryStream(png)));
#else
        return Task.FromResult<Bitmap?>(null);
#endif
    }

#if WINDOWS
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct SHFILEINFO
    {
        public IntPtr hIcon; public int iIcon; public uint dwAttributes;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szDisplayName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string szTypeName;
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr SHGetFileInfoW(string path, uint attrs, ref SHFILEINFO info, uint size, uint flags);
    [DllImport("user32.dll")] private static extern bool DestroyIcon(IntPtr h);
    private const uint SHGFI_ICON = 0x100, SHGFI_LARGEICON = 0x0;

    /// <summary>The program's 32×32 icon as PNG bytes (through WPF's imaging, available on Windows only).</summary>
    private static byte[]? ExtractPng(string path)
    {
        var info = new SHFILEINFO();
        var r = SHGetFileInfoW(path, 0, ref info, (uint)Marshal.SizeOf<SHFILEINFO>(), SHGFI_ICON | SHGFI_LARGEICON);
        if (r == IntPtr.Zero || info.hIcon == IntPtr.Zero) return null;
        try
        {
            var src = System.Windows.Interop.Imaging.CreateBitmapSourceFromHIcon(info.hIcon, System.Windows.Int32Rect.Empty,
                System.Windows.Media.Imaging.BitmapSizeOptions.FromEmptyOptions());
            var enc = new System.Windows.Media.Imaging.PngBitmapEncoder();
            enc.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(src));
            using var ms = new MemoryStream();
            enc.Save(ms);
            return ms.ToArray();
        }
        catch { return null; }
        finally { DestroyIcon(info.hIcon); }
    }
#endif

    private static async Task<Bitmap?> LoadFavicon(string domain)
    {
        var cache = Paths.File(Path.Combine("favicons", Safe(domain) + ".png"));
        if (File.Exists(cache)) { try { return new Bitmap(cache); } catch { try { File.Delete(cache); } catch { } } }
        foreach (var url in await Candidates(domain))
        {
            try
            {
                using var resp = await Http.GetAsync(url);
                if (!resp.IsSuccessStatusCode) continue;
                var bytes = await resp.Content.ReadAsByteArrayAsync();
                Bitmap bmp;
                try { bmp = new Bitmap(new MemoryStream(bytes)); } catch { continue; }   // svg, html, broken
                if (bmp.PixelSize.Width < 8) continue;
                Directory.CreateDirectory(Path.GetDirectoryName(cache)!);
                try { bmp.Save(cache); } catch { }
                return bmp;
            }
            catch { }
        }
        return null;
    }

    private static readonly Regex LinkRx = new("<link[^>]+rel=[\"'][^\"']*icon[^\"']*[\"'][^>]*>", RegexOptions.IgnoreCase);
    private static readonly Regex HrefRx = new("href=[\"']([^\"']+)[\"']", RegexOptions.IgnoreCase);

    /// <summary>The page's own &lt;link rel="icon"&gt;, then apple-touch-icon, then /favicon.ico.</summary>
    private static async Task<List<Uri>> Candidates(string domain)
    {
        var list = new List<Uri>();
        // A name that is not a plain host (a space, an odd character) just gets no logo, never an exception.
        if (!Uri.TryCreate($"https://{domain}/", UriKind.Absolute, out var home) || home.Host.Length == 0) return list;
        try
        {
            var html = await Http.GetStringAsync(home);
            if (html.Length > 200_000) html = html[..200_000];
            foreach (Match m in LinkRx.Matches(html))
            {
                var h = HrefRx.Match(m.Value);
                if (!h.Success) continue;
                var raw = System.Net.WebUtility.HtmlDecode(h.Groups[1].Value);
                if (Uri.TryCreate(home, raw, out var u) && !u.AbsolutePath.EndsWith(".svg", StringComparison.OrdinalIgnoreCase)) list.Add(u);
            }
        }
        catch { }
        list.Add(new Uri(home, "/apple-touch-icon.png"));
        list.Add(new Uri(home, "/favicon.ico"));
        return list;
    }

    /// <summary>Runs `apply` on the UI thread when the icon is ready.</summary>
    public static void Load(Task<Bitmap?> task, Action<Bitmap> apply)
    {
        if (task.IsCompletedSuccessfully) { if (task.Result is Bitmap b) apply(b); return; }
        task.ContinueWith(t =>
        {
            if (t.IsCompletedSuccessfully && t.Result is Bitmap bmp) Dispatcher.UIThread.Post(() => apply(bmp));
        }, TaskScheduler.Default);
    }
}
