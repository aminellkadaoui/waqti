using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json.Nodes;
using Waqti.Core.Blocking;

namespace Waqti.Core.Assistant;

/// <summary>What is set up and used (the Mac's AuditFacts, for the features Windows has).</summary>
public sealed record AuditFacts
{
    public bool PrayerSourceSet { get; init; }
    public int PrayerDaysLeft { get; init; }
    public bool CalendarAdded { get; init; }
    public bool BlockingServiceInstalled { get; init; }
    public bool ExtensionConnected { get; init; }
    public int BlockLists { get; init; }
    public int BlockListsEnabled { get; init; }
    public int LockedLists { get; init; }
    public int FocusSessionsThisWeek { get; init; }
    public int ReviewedSessionsThisWeek { get; init; }
    public int Tasks { get; init; }
    public int OpenTasks { get; init; }
    public bool ReportsViewed { get; init; }
    public bool TrackingOn { get; init; }
    public bool AskWhenBack { get; init; }
    public bool FreezeScheduled { get; init; }
    public bool AssistantReady { get; init; }

    /// <summary>Reads what the toolbox can see (also works from the --mcp process, from the files).</summary>
    public static AuditFacts Gather(WaqtToolbox t)
    {
        var now = t.Now();
        var lists = t.GetBlocks().Where(b => !BlockList.IsQuickFocus(b)).ToList();
        var week = t.Focus.Sessions.Where(s => s.Start >= now.AddDays(-7)).ToList();
        bool freeze = false;
        try { freeze = AppleJson.Load<FreezePlan>(Path.Combine(t.Folder, "freeze.json"))?.ScheduleOn ?? false; } catch { }
        bool service = false, extension = false;
        try { service = WaqtToolbox.ServiceInstalled?.Invoke() ?? false; } catch { }
        try { extension = WaqtToolbox.ExtensionConnected?.Invoke() ?? false; } catch { }
        return new AuditFacts
        {
            PrayerSourceSet = t.Settings.CurrentPrayerSource != null || t.Prayers.Months.Count > 0,
            PrayerDaysLeft = t.Prayers.DaysCovered(now),
            CalendarAdded = t.Settings.CalendarFeeds.Count > 0,
            BlockingServiceInstalled = service,
            ExtensionConnected = extension,
            BlockLists = lists.Count,
            BlockListsEnabled = lists.Count(b => b.Enabled),
            LockedLists = lists.Count(b => b.Lock.Kind != LockKind.None),
            FocusSessionsThisWeek = week.Count,
            ReviewedSessionsThisWeek = week.Count(s => s.Rating != null || s.Note.Length > 0),
            Tasks = t.Tasks.Tasks.Count,
            OpenTasks = t.Tasks.Tasks.Count(x => x.Status != Waqti.Core.Tasks.TaskItemStatus.Done),
            ReportsViewed = t.Settings.ReportsViewedAt is DateTime r && now - r < TimeSpan.FromDays(30),
            TrackingOn = !t.Settings.TrackingPaused,
            AskWhenBack = t.Settings.AskWhenBack,
            FreezeScheduled = freeze,
            AssistantReady = t.Settings.AssistantProvider != null,
        };
    }
}

public sealed record AuditItem(string Id, bool Used, string TitleAr, string TitleEn, string HowAr, string HowEn)
{
    public JsonObject Json => J.Obj(("id", Id), ("used", Used), ("feature", TitleAr), ("feature_en", TitleEn), ("how_to", HowAr), ("how_to_en", HowEn));
}

/// <summary>«هل أستخدم كل قوة التطبيق؟»: pure, tested. Same ids as the Mac where the feature exists on Windows.</summary>
public static class FeatureAudit
{
    public static List<AuditItem> Run(AuditFacts f)
    {
        AuditItem I(string id, bool used, string ta, string te, string ha, string he) => new(id, used, ta, te, ha, he);
        return new List<AuditItem>
        {
            I("tracking", f.TrackingOn, "تسجيل النشاط", "Activity tracking",
                "الإعدادات › التتبع › فعّل «تسجيل النشاط».", "Settings › Tracking › turn on «Track activity»."),
            I("prayer_source", f.PrayerSourceSet && f.PrayerDaysLeft > 0, "مواقيت الصلاة", "Prayer times",
                "الصلاة › «إعداد المواقيت»: اختر بلدك ومدينتك أو ارفع ملف الشهر.", "Prayer › «Set up times»: pick your country and city, or upload the month's file."),
            I("calendar", f.CalendarAdded, "التقويم", "Calendar",
                "التقويم › «إضافة تقويم برابط iCal»: تظهر أحداثك ويصبح كل تقويم مشروعًا.", "Calendar › «Add a calendar by iCal link»: your events show and each calendar becomes a project."),
            I("blocking_service", f.BlockingServiceInstalled, "خدمة حظر المواقع", "Website-blocking service",
                "الحظر › «تثبيت خدمة الحظر» (موافقة المسؤول مرة واحدة) لتُحظر المواقع في كل المتصفحات.", "Blocks › «Install the blocking service» (administrator approval once) so sites are blocked in every browser."),
            I("extension", f.ExtensionConnected, "إضافة المتصفح", "Browser extension",
                "الحظر › «إضافة المتصفح»: حمّلها في Chrome/Edge/Brave لحظر أجزاء من المواقع مثل Reels وShorts.", "Blocks › «Browser extension»: load it in Chrome/Edge/Brave to block parts of sites like Reels and Shorts."),
            I("block_lists", f.BlockLists > 0, "قوائم الحظر", "Block lists",
                "الحظر › «حظر جديد»: أضف المواقع والتطبيقات، واختر جدولًا وقفلًا.", "Blocks › «New block»: add sites and apps, pick a schedule and a lock."),
            I("locks", f.LockedLists > 0, "أقفال الحظر", "Block locks",
                "في محرر الحظر › القفل: مؤقت أو نص عشوائي أو حتى إعادة التشغيل، فلا تستسلم بسهولة.", "Block editor › Lock: a timer, random text or until restart, so you don't give in easily."),
            I("focus_sessions", f.FocusSessionsThisWeek > 0, "جلسات التركيز", "Focus sessions",
                "جلسات التركيز › «ابدأ جلسة»: اكتب ما ستعمل عليه والمدة وقائمة الحظر.", "Focus sessions › «Start a session»: what you'll work on, how long, and the block list."),
            I("session_review", f.ReviewedSessionsThisWeek > 0, "مراجعة الجلسة", "Session review",
                "في نهاية كل جلسة قيّمها واكتب ملاحظة، لتعرف ما يشتتك.", "At the end of each session rate it and add a note, to learn what distracts you."),
            I("tasks", f.Tasks > 0, "المهام", "Tasks",
                "المهام › «مهمة جديدة»، أو استورد قاعدة Notion بصيغة CSV.", "Tasks › «New task», or import a Notion database as CSV."),
            I("reports", f.ReportsViewed, "التقارير", "Reports",
                "التقارير: نسبة تركيزك ووقت الجهاز وأكثر ما يشتتك، لليوم أو الأسبوع.", "Reports: your focus %, device time and top distractions, for the day or the week."),
            I("away", f.AskWhenBack, "ماذا فعلت أثناء غيابك؟", "What did you do while away?",
                "الإعدادات › التتبع › «اسألني عمّا فعلته عند عودتي».", "Settings › Tracking › «Ask me what I did when I come back»."),
            I("freeze", f.FreezeScheduled, "تجميد الجهاز", "Freeze the PC",
                "الحظر › «تجميد الجهاز»: جدول يغطي الشاشة في أوقات الراحة أو النوم.", "Blocks › «Freeze the PC»: a schedule that covers the screen at rest or bedtime."),
        };
    }

    public static JsonObject Result(AuditFacts f)
    {
        var items = Run(f);
        var unused = items.Where(i => !i.Used).ToList();
        return J.Obj(("used_count", items.Count - unused.Count), ("total", items.Count),
            ("unused", J.Arr(unused.Select(i => (JsonNode?)i.Json))), ("used", J.Strings(items.Where(i => i.Used).Select(i => i.TitleAr))));
    }
}
