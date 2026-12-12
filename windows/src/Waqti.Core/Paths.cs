using System;
using System.IO;

namespace Waqti.Core;

/// <summary>Where Waqti keeps its files. Windows: %APPDATA%\Waqt (same file names as the Mac app's
/// ~/Library/Application Support/Waqt). Set WAQTI_DATA to use another folder (tests, previews).</summary>
public static class Paths
{
    private static string? _folder;

    public static string Folder
    {
        get
        {
            if (_folder != null) return _folder;
            var env = Environment.GetEnvironmentVariable("WAQTI_DATA");
            if (!string.IsNullOrWhiteSpace(env)) _folder = env;
            else if (OperatingSystem.IsMacOS())
                // A UI preview on the Mac must not touch the real Mac app's data.
                _folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
                    "Library", "Application Support", "Waqt-Windows-Preview");
            else
                _folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Waqt");
            Directory.CreateDirectory(_folder);
            return _folder;
        }
        set { _folder = value; Directory.CreateDirectory(value); }
    }

    public static string File(string name) => Path.Combine(Folder, name);

    /// <summary>Writes through a temp file, like Swift's .atomic option.</summary>
    public static void WriteAtomic(string path, string text)
    {
        var dir = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
        var tmp = path + ".tmp";
        System.IO.File.WriteAllText(tmp, text, new System.Text.UTF8Encoding(false));
        System.IO.File.Move(tmp, path, true);
    }
}
