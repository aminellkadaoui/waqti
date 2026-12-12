using System;
using System.Diagnostics;
using System.IO;
using Avalonia.Threading;
using Waqti.Core;

namespace Waqti.App.Platform;

/// <summary>Plays the reminder sounds chosen in Settings › «الأصوات» (Mac: SoundPrefs.play/stop). Windows sounds are
/// the .wav files in C:\Windows\Media; the chosen adhan file (mp3, m4a, wav…) plays in full through Windows Media
/// Player's engine until it ends or «صلّيت» stops it. On a Mac preview, afplay stands in.</summary>
public static class Sounds
{
    private static object? _playing;

    public static void Play(SoundSlot slot)
    {
        var st = AppState.Shared?.Settings;
        if (st == null) return;
        Play(SoundPrefs.Value(st, slot));
    }

    public static void Play(string value)
    {
        if (Dispatcher.UIThread.CheckAccess()) PlayNow(value);
        else Dispatcher.UIThread.Post(() => PlayNow(value));
    }

    public static void Stop()
    {
        if (Dispatcher.UIThread.CheckAccess()) StopNow();
        else Dispatcher.UIThread.Post(StopNow);
    }

    /// <summary>Full path of a Windows sound, or null if this PC does not have it.</summary>
    public static string? SystemSoundPath(string name)
    {
        if (OperatingSystem.IsWindows())
        {
            var p = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "Media", name + ".wav");
            return File.Exists(p) ? p : null;
        }
        // Mac preview: any macOS sound, just to hear that something plays.
        const string mac = "/System/Library/Sounds/Glass.aiff";
        return File.Exists(mac) ? mac : null;
    }

    private static void PlayNow(string value)
    {
        StopNow();
        if (value == SoundPrefs.None) return;
        string? path = value == SoundPrefs.AdhanFileValue
            ? SoundPrefs.AdhanFile() ?? SystemSoundPath(SoundPrefs.Default(SoundSlot.Adhan))
            : SystemSoundPath(value);
        if (path == null) return;
        try { _playing = Start(path); } catch { _playing = null; }
    }

    private static object? Start(string path)
    {
#if WINDOWS
        if (path.EndsWith(".wav", StringComparison.OrdinalIgnoreCase) && path.StartsWith(Environment.GetFolderPath(Environment.SpecialFolder.Windows), StringComparison.OrdinalIgnoreCase))
        {
            var sp = new System.Media.SoundPlayer(path);
            sp.Play();
            return sp;
        }
        var mp = new System.Windows.Media.MediaPlayer { Volume = 1 };
        mp.Open(new Uri(path));
        mp.Play();
        return mp;
#else
        if (OperatingSystem.IsMacOS())
            return Process.Start(new ProcessStartInfo("/usr/bin/afplay") { ArgumentList = { path }, UseShellExecute = false });
        return null;
#endif
    }

    private static void StopNow()
    {
        var p = _playing;
        _playing = null;
        try
        {
            switch (p)
            {
#if WINDOWS
                case System.Media.SoundPlayer sp: sp.Stop(); sp.Dispose(); break;
                case System.Windows.Media.MediaPlayer mp: mp.Stop(); mp.Close(); break;
#endif
                case Process pr: if (!pr.HasExited) pr.Kill(); pr.Dispose(); break;
            }
        }
        catch { }
    }
}
