using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

namespace Waqti.Core.Assistant;

/// <summary>One block of the assistant's answer (the Mac's ChatMarkdown.Block).</summary>
public abstract record MdBlock
{
    public sealed record Heading(int Level, string Text) : MdBlock;
    public sealed record Paragraph(string Text) : MdBlock;
    public sealed record Bullet(int Depth, string Text) : MdBlock;
    public sealed record Numbered(int Depth, string Number, string Text) : MdBlock;
    public sealed record Quote(string Text) : MdBlock;
    public sealed record Code(string Text) : MdBlock;
    public sealed record Rule : MdBlock;
    public sealed record Table(IReadOnlyList<IReadOnlyList<string>> Rows) : MdBlock
    {
        public bool Equals(Table? other) =>
            other is not null && Rows.Count == other.Rows.Count && Rows.Zip(other.Rows).All(p => p.First.SequenceEqual(p.Second));
        public override int GetHashCode() => Rows.Count;
    }
}

/// <summary>A piece of inline text: plain, **bold**, *italic* or `code`.</summary>
public sealed record MdRun(string Text, bool Bold = false, bool Italic = false, bool Code = false);

/// <summary>The assistant's Markdown as real blocks (the Mac's ChatMarkdown.blocks / inline): headings, paragraphs,
/// bullet and numbered lists, quotes, code and simple tables. Pure, so it is unit-tested; the chat view draws it.
/// Arabic lines get a right-to-left mark first, so «Brave Browser: 4 ساعات» stays in reading order.</summary>
public static class ChatMarkdown
{
    private static readonly Regex HeadingRx = new(@"^(#{1,6})\s+(.+)$");
    private static readonly Regex RuleRx = new(@"^([-*_]\s*){3,}$");
    private static readonly Regex BulletRx = new(@"^[-*•+]\s+(.+)$");
    private static readonly Regex NumberedRx = new(@"^(\d{1,3})[.)]\s+(.+)$");
    private static readonly Regex QuoteRx = new(@"^>\s?(.*)$");
    public const char RightToLeftMark = '\u200F';

    /// <summary>Splits the text into blocks.</summary>
    public static List<MdBlock> Blocks(string text)
    {
        var out_ = new List<MdBlock>();
        var para = new List<string>();
        var table = new List<IReadOnlyList<string>>();
        List<string>? code = null;
        void FlushPara() { if (para.Count > 0) { out_.Add(new MdBlock.Paragraph(string.Join("\n", para))); para.Clear(); } }
        void FlushTable() { if (table.Count > 0) { out_.Add(new MdBlock.Table(table.ToList())); table.Clear(); } }
        foreach (var raw in (text ?? "").Replace("\r\n", "\n").Split('\n'))
        {
            var line = raw.Trim(' ', '\t');
            if (line.StartsWith("```", StringComparison.Ordinal))
            {
                if (code != null) { out_.Add(new MdBlock.Code(string.Join("\n", code))); code = null; }
                else { FlushPara(); FlushTable(); code = new List<string>(); }
                continue;
            }
            if (code != null) { code.Add(raw); continue; }
            if (line.Length > 1 && line.StartsWith('|') && line.EndsWith('|'))
            {
                FlushPara();
                var cells = line[1..^1].Split('|').Select(c => c.Trim(' ', '\t')).ToList();
                if (!cells.All(c => c.All(ch => ch is '-' or ':' or ' '))) table.Add(cells);
                continue;
            }
            FlushTable();
            if (line.Length == 0) { FlushPara(); continue; }
            int indent = 0;
            foreach (var ch in raw) { if (ch == ' ') indent += 1; else if (ch == '\t') indent += 4; else break; }
            int depth = Math.Min(3, indent / 2);
            Match m;
            if ((m = HeadingRx.Match(line)).Success)
            {
                FlushPara(); out_.Add(new MdBlock.Heading(m.Groups[1].Length, m.Groups[2].Value.Trim('#', ' '))); continue;
            }
            if (RuleRx.IsMatch(line)) { FlushPara(); out_.Add(new MdBlock.Rule()); continue; }
            if ((m = BulletRx.Match(line)).Success) { FlushPara(); out_.Add(new MdBlock.Bullet(depth, m.Groups[1].Value)); continue; }
            if ((m = NumberedRx.Match(line)).Success) { FlushPara(); out_.Add(new MdBlock.Numbered(depth, m.Groups[1].Value + ".", m.Groups[2].Value)); continue; }
            if ((m = QuoteRx.Match(line)).Success) { FlushPara(); out_.Add(new MdBlock.Quote(m.Groups[1].Value)); continue; }
            para.Add(line);
        }
        if (code != null) out_.Add(new MdBlock.Code(string.Join("\n", code)));
        FlushPara(); FlushTable();
        return out_;
    }

    /// <summary>True when the text has Arabic letters in it.</summary>
    public static bool HasArabic(string s) => s.Any(c => c is >= '\u0600' and <= '\u06FF' or >= '\u0750' and <= '\u077F');

    /// <summary>Inline Markdown (bold, italic, code; links keep their text), with a right-to-left mark first when the
    /// line has Arabic in it.</summary>
    public static List<MdRun> Inline(string s)
    {
        var runs = new List<MdRun>();
        var plain = new StringBuilder();
        void Add(MdRun r) { FlushPlain(); runs.Add(r); }
        void FlushPlain() { if (plain.Length > 0) { runs.Add(new MdRun(plain.ToString())); plain.Clear(); } }
        int i = 0;
        while (i < s.Length)
        {
            char c = s[i];
            if (c == '`')
            {
                int j = s.IndexOf('`', i + 1);
                if (j > i + 1) { Add(new MdRun(s[(i + 1)..j], Code: true)); i = j + 1; continue; }
            }
            if ((c == '*' || c == '_') && i + 1 < s.Length && s[i + 1] == c)
            {
                var mark = new string(c, 2);
                int j = s.IndexOf(mark, i + 2, StringComparison.Ordinal);
                if (j > i + 2 && !char.IsWhiteSpace(s[i + 2]) && !char.IsWhiteSpace(s[j - 1]))
                {
                    foreach (var r in Inline(s[(i + 2)..j])) Add(r with { Text = r.Text.TrimStart(RightToLeftMark), Bold = true });
                    i = j + 2; continue;
                }
            }
            if ((c == '*' || c == '_') && i + 1 < s.Length && !char.IsWhiteSpace(s[i + 1])
                && (c == '*' || i == 0 || !char.IsLetterOrDigit(s[i - 1])))
            {
                int j = i + 1;
                while ((j = s.IndexOf(c, j)) > 0)
                {
                    bool closes = !char.IsWhiteSpace(s[j - 1]) && (j + 1 >= s.Length || s[j + 1] != c)
                        && (c == '*' || j + 1 >= s.Length || !char.IsLetterOrDigit(s[j + 1]));
                    if (closes) break;
                    j++;
                }
                if (j > i + 1) { Add(new MdRun(s[(i + 1)..j], Italic: true)); i = j + 1; continue; }
            }
            if (c == '[')
            {
                int close = s.IndexOf("](", i + 1, StringComparison.Ordinal);
                int end = close > 0 ? s.IndexOf(')', close + 2) : -1;
                if (close > i + 1 && end > close) { plain.Append(s, i + 1, close - i - 1); i = end + 1; continue; }
            }
            plain.Append(c);
            i++;
        }
        FlushPlain();
        if (HasArabic(s))
        {
            if (runs.Count == 0) runs.Add(new MdRun(RightToLeftMark.ToString()));
            else runs[0] = runs[0] with { Text = RightToLeftMark + runs[0].Text };
        }
        return runs;
    }
}
