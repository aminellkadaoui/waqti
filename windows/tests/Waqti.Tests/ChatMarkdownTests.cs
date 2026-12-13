using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;
using Waqti.Core;
using Waqti.Core.Assistant;
using Xunit;

namespace Waqti.Tests;

/// <summary>The assistant's Markdown blocks and inline runs (mirrors the Mac's testChatMarkdownBlocks), plus the
/// chat's status phrases and report-card dates.</summary>
public class ChatMarkdownTests
{
    public ChatMarkdownTests() { L.Load("ar"); }

    [Fact]
    public void BlocksLikeTheMac()
    {
        var b = ChatMarkdown.Blocks("### عنوان\nسطر أول\nسطر ثان\n\n* نقطة\n  - فرعية\n1. Brave: 4 ساعات\n---\n> نصيحة\n| أ | ب |\n|---|---|\n| 1 | 2 |\n```\ncode\n```");
        var expected = new List<MdBlock>
        {
            new MdBlock.Heading(3, "عنوان"), new MdBlock.Paragraph("سطر أول\nسطر ثان"), new MdBlock.Bullet(0, "نقطة"), new MdBlock.Bullet(1, "فرعية"),
            new MdBlock.Numbered(0, "1.", "Brave: 4 ساعات"), new MdBlock.Rule(), new MdBlock.Quote("نصيحة"),
            new MdBlock.Table(new List<IReadOnlyList<string>> { new[] { "أ", "ب" }, new[] { "1", "2" } }), new MdBlock.Code("code"),
        };
        Assert.Equal(expected, b);
    }

    [Fact]
    public void BlocksEdgeCases()
    {
        Assert.Empty(ChatMarkdown.Blocks(""));
        Assert.Equal(new MdBlock[] { new MdBlock.Paragraph("a"), new MdBlock.Paragraph("b") }, ChatMarkdown.Blocks("a\r\n\r\nb"));
        // Numbers with ")" become "n.", deep indents stop at 3, tabs count 4 spaces.
        Assert.Equal(new MdBlock[] { new MdBlock.Numbered(0, "2.", "x"), new MdBlock.Bullet(3, "y"), new MdBlock.Bullet(2, "z") },
            ChatMarkdown.Blocks("2) x\n          - y\n\t- z"));
        // An unclosed code fence keeps its lines as they are (indent included).
        Assert.Equal(new MdBlock[] { new MdBlock.Paragraph("before"), new MdBlock.Code("  let x = 1") }, ChatMarkdown.Blocks("before\n```swift\n  let x = 1"));
        // Headings drop trailing #'s; "***" is a rule, "** bold**" text stays a paragraph.
        Assert.Equal(new MdBlock[] { new MdBlock.Heading(1, "Title"), new MdBlock.Rule(), new MdBlock.Paragraph("**bold** text") },
            ChatMarkdown.Blocks("# Title #\n***\n**bold** text"));
        Assert.NotEqual<MdBlock>(new MdBlock.Table(new List<IReadOnlyList<string>> { new[] { "a" } }), new MdBlock.Table(new List<IReadOnlyList<string>> { new[] { "b" } }));
    }

    [Fact]
    public void InlineRunsAndDirection()
    {
        var r = ChatMarkdown.Inline("Brave: 4 ساعات");
        Assert.Equal('\u200F', r[0].Text[0]);
        Assert.Equal('B', ChatMarkdown.Inline("Brave only")[0].Text[0]);
        Assert.Equal(new[] { new MdRun("\u200Fركّزت "), new MdRun("87%", Bold: true), new MdRun(" من "), new MdRun("وقتك", Italic: true), new MdRun(" "), new MdRun("Waqti", Code: true) },
            ChatMarkdown.Inline("ركّزت **87%** من *وقتك* `Waqti`"));
        Assert.Equal(new[] { new MdRun("see "), new MdRun("docs"), new MdRun(" and snake_case_name") }.Select(x => x.Text).Aggregate((a, b) => a + b),
            string.Concat(ChatMarkdown.Inline("see [docs](https://x.y) and snake_case_name").Select(x => x.Text)));
        Assert.Single(ChatMarkdown.Inline("5 * 3 = 15"));
        Assert.Equal(new[] { new MdRun("bold", Bold: true) }, ChatMarkdown.Inline("__bold__"));
    }

    [Fact]
    public void StatusPhrasesAndReportDates()
    {
        Assert.Equal(L.T("جاري قراءة تقريرك…"), AssistantStore.ToolStatus("report"));
        Assert.Equal(L.T("جاري تجهيز جلسة التركيز…"), AssistantStore.ToolStatus("start_focus_session"));
        Assert.Equal(L.T("جاري التنفيذ…"), AssistantStore.ToolStatus("something_else"));
        var now = new DateTime(2026, 12, 13, 9, 30, 0, DateTimeKind.Local);
        Assert.Equal(now, AssistantStore.ParseDate(J.Date(now).Str()));
        Assert.Null(AssistantStore.ParseDate("not a date"));
    }

    [Fact]
    public void ReportSampleShowsTheCard()
    {
        var dir = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "waqti-md-" + Guid.NewGuid().ToString("N"));
        var s = new AssistantStore(Settings.Load(dir));
        s.LoadReportSample();
        var card = Assert.Single(s.Items, i => i.Kind == AssistantStore.ItemKind.Card);
        Assert.Equal(L.T("تقرير الأسبوع"), card.Text);
        Assert.Equal(87, card.Card!.Value.Get("focus_percent").Int());
        Assert.True(card.Card.From < card.Card.To);
        Assert.Equal(L.T("جاري التفكير…"), s.Status);
        try { System.IO.Directory.Delete(dir, true); } catch { }
    }
}
