using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace Waqti.Core;

public enum SoundSlot { Adhan, Prep, Other }

/// <summary>Which sound plays for each kind of reminder (the Mac app's SoundPrefs). Kept in settings.json;
/// "adhanFile" plays the audio file the user chose (a full adhan recording, copied into the data folder),
/// "none" is silent, anything else is a Windows sound (a file in C:\Windows\Media).</summary>
public static class SoundPrefs
{
    public const string None = "none";
    public const string AdhanFileValue = "adhanFile";

    public static readonly SoundSlot[] Slots = { SoundSlot.Adhan, SoundSlot.Prep, SoundSlot.Other };

    public static string Key(SoundSlot s) => s switch { SoundSlot.Adhan => "adhan", SoundSlot.Prep => "prep", _ => "other" };

    public static string Title(SoundSlot s) => s switch
    {
        SoundSlot.Adhan => L.T("عند الأذان"), SoundSlot.Prep => L.T("قبل الأذان (الاستعداد)"), _ => L.T("باقي الإشعارات"),
    };

    /// <summary>Windows sounds (C:\Windows\Media\&lt;name&gt;.wav), in the order they are offered.</summary>
    public static readonly string[] SystemSounds =
    {
        "Windows Notify Calendar", "Windows Notify Messaging", "Windows Notify System Generic", "Windows Notify Email",
        "Windows Proximity Notification", "Windows Message Nudge", "Windows Background", "Windows Ding", "Windows Exclamation",
        "chimes", "chord", "ding", "notify", "tada", "Alarm01", "Alarm02", "Alarm03", "Alarm05", "Ring01",
    };

    public sealed record Preset(string Id, string TitleKey, IReadOnlyDictionary<SoundSlot, string> Values)
    {
        public string Title => L.T(TitleKey);
    }

    public static readonly Preset[] Presets =
    {
        new("default", "الافتراضي", new Dictionary<SoundSlot, string> { [SoundSlot.Adhan] = "Windows Notify Calendar", [SoundSlot.Prep] = "Windows Notify Messaging", [SoundSlot.Other] = "Windows Notify System Generic" }),
        new("adhan", "أذان كامل", new Dictionary<SoundSlot, string> { [SoundSlot.Adhan] = AdhanFileValue, [SoundSlot.Prep] = "Windows Notify Messaging", [SoundSlot.Other] = "Windows Notify System Generic" }),
        new("strong", "تنبيه قوي", new Dictionary<SoundSlot, string> { [SoundSlot.Adhan] = "Alarm01", [SoundSlot.Prep] = "Alarm03", [SoundSlot.Other] = "Windows Exclamation" }),
        new("calm", "هادئ", new Dictionary<SoundSlot, string> { [SoundSlot.Adhan] = "chimes", [SoundSlot.Prep] = None, [SoundSlot.Other] = None }),
        new("silent", "بلا صوت", new Dictionary<SoundSlot, string> { [SoundSlot.Adhan] = None, [SoundSlot.Prep] = None, [SoundSlot.Other] = None }),
    };

    public static string Default(SoundSlot s) => Presets[0].Values[s];

    public static string Value(Settings st, SoundSlot s) =>
        st.Sounds.TryGetValue(Key(s), out var v) && !string.IsNullOrEmpty(v) ? v : Default(s);

    public static void Set(Settings st, SoundSlot s, string value, bool save = true)
    {
        st.Sounds[Key(s)] = value;
        if (save) st.Save();
    }

    public static void Apply(Settings st, Preset p)
    {
        foreach (var (slot, v) in p.Values) Set(st, slot, v, save: false);
        st.Save();
    }

    /// <summary>Which preset the current choice matches, if any.</summary>
    public static Preset? Matching(Settings st) => Presets.FirstOrDefault(p => Slots.All(s => p.Values[s] == Value(st, s)));

    public static string SoundsFolder(string? folder = null) => Path.Combine(folder ?? Paths.Folder, "sounds");

    /// <summary>The chosen adhan file (sounds\adhan.&lt;ext&gt;), if any.</summary>
    public static string? AdhanFile(string? folder = null)
    {
        var dir = SoundsFolder(folder);
        if (!Directory.Exists(dir)) return null;
        return Directory.EnumerateFiles(dir).FirstOrDefault(f => Path.GetFileName(f).StartsWith("adhan.", StringComparison.OrdinalIgnoreCase) && !f.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase));
    }

    /// <summary>Copies a chosen audio file into Waqti's folder so it keeps working if the original moves.
    /// Replaces the previous one. Returns the new path.</summary>
    public static string ImportAdhan(string source, string? folder = null)
    {
        var dir = SoundsFolder(folder);
        Directory.CreateDirectory(dir);
        var ext = Path.GetExtension(source);
        if (string.IsNullOrEmpty(ext)) ext = ".m4a";
        var dst = Path.Combine(dir, "adhan" + ext.ToLowerInvariant());
        var tmp = Path.Combine(dir, "import.tmp");
        File.Copy(source, tmp, true);
        if (AdhanFile(folder) is string old && File.Exists(old)) File.Delete(old);
        File.Move(tmp, dst, true);
        return dst;
    }
}
