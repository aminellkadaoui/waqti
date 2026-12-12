using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;

namespace Waqti.Core;

/// <summary>Interface strings. Keys are the Arabic source strings exactly as in the Mac app
/// (Resources/Localization/&lt;lang&gt;.lproj/Localizable.strings), with Swift's placeholders
/// (%@, %lld, %1$@, %%). tools/strings_to_json.py turns those files into Strings/&lt;lang&gt;.json.</summary>
public static class L
{
    public static readonly string[] Supported = { "ar", "en", "fr", "es" };
    private static Dictionary<string, string> _table = new();

    /// <summary>Language the interface shows now ("ar", "en", "fr", "es").</summary>
    public static string Code { get; private set; } = "ar";
    public static bool IsRightToLeft => Code == "ar";

    /// <summary>Culture for dates in the interface (Moroccan Arabic for Arabic, as on the Mac).</summary>
    public static CultureInfo Culture
    {
        get
        {
            try { return CultureInfo.GetCultureInfo(Code == "ar" ? "ar-MA" : Code); }
            catch { return CultureInfo.InvariantCulture; }
        }
    }

    /// <summary>"system" or a code. System = the Windows display language when it is one of ours, else Arabic
    /// (the source language, like the Mac app's defaultLocalization).</summary>
    public static string Resolve(string choice)
    {
        if (Supported.Contains(choice)) return choice;
        var sys = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;
        return Supported.Contains(sys) ? sys : "ar";
    }

    public static void Load(string choice)
    {
        Code = Resolve(choice);
        _table = Read(Code);
    }

    public static Dictionary<string, string> Read(string code)
    {
        var asm = typeof(L).Assembly;
        using var s = asm.GetManifestResourceStream($"Waqti.Strings.{code}.json");
        if (s == null) return new Dictionary<string, string>();
        using var r = new StreamReader(s, Encoding.UTF8);
        return JsonSerializer.Deserialize<Dictionary<string, string>>(r.ReadToEnd()) ?? new();
    }

    public static bool Has(string key) => _table.ContainsKey(key);

    /// <summary>Translate a key and fill its placeholders. Missing keys show the Arabic source.</summary>
    public static string T(string key, params object?[] args)
    {
        var fmt = _table.TryGetValue(key, out var v) && !string.IsNullOrEmpty(v) ? v : key;
        return Format(fmt, args);
    }

    /// <summary>printf-style formatting for Apple format strings: %@, %d, %ld, %lld, %f, positional %2$@, and %%.</summary>
    public static string Format(string fmt, params object?[] args)
    {
        if (fmt.IndexOf('%') < 0) return fmt;
        var sb = new StringBuilder();
        int next = 0;
        for (int i = 0; i < fmt.Length; i++)
        {
            char c = fmt[i];
            if (c != '%' || i == fmt.Length - 1) { sb.Append(c); continue; }
            int j = i + 1;
            if (fmt[j] == '%') { sb.Append('%'); i = j; continue; }
            // Optional position "N$"
            int pos = -1, k = j;
            while (k < fmt.Length && char.IsDigit(fmt[k])) k++;
            if (k > j && k < fmt.Length && fmt[k] == '$') { pos = int.Parse(fmt.Substring(j, k - j)) - 1; j = k + 1; }
            // Length modifiers + conversion
            int m = j;
            while (m < fmt.Length && (fmt[m] == 'l' || fmt[m] == 'h' || fmt[m] == 'q' || fmt[m] == 'z')) m++;
            if (m >= fmt.Length) { sb.Append(fmt, i, fmt.Length - i); break; }
            char conv = fmt[m];
            if ("@dDiuUfFgGxXsc".IndexOf(conv) < 0) { sb.Append(c); continue; }
            int idx = pos >= 0 ? pos : next++;
            object? a = idx < args.Length ? args[idx] : null;
            sb.Append(conv switch
            {
                'f' or 'F' or 'g' or 'G' => Convert.ToDouble(a ?? 0, CultureInfo.InvariantCulture).ToString("0.##", CultureInfo.InvariantCulture),
                _ => a is IFormattable f ? f.ToString(null, CultureInfo.InvariantCulture) : a?.ToString() ?? "",
            });
            i = m;
        }
        return sb.ToString();
    }
}
