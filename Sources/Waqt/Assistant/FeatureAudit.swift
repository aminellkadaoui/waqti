import ApplicationServices
import EventKit
import Foundation
import UserNotifications

/// «هل أستخدم كل قوة التطبيق؟»: which features are set up and used, and a one-line how-to for the rest.
/// `AuditFacts.gather` reads the Mac (files, settings, permissions); `FeatureAudit.run` is pure and tested.
struct AuditFacts: Equatable {
    var prayerSourceSet = false
    var prayerDaysLeft = 0
    var prayerCalendarEvents = false
    var calendarAccess = false
    var accessibility = false
    var blockingServiceInstalled = false
    var extensionConnected = false
    var blockLists = 0
    var blockListsEnabled = 0
    var lockedLists = 0
    var focusSessionsThisWeek = 0
    var reviewedSessionsThisWeek = 0
    var tasks = 0
    var openTasks = 0
    var iPhoneSync = false
    var notifications = false
    var reportsViewed = false
    var dailyReport = false
    var trackingOn = false
    var askWhenBack = false
    var workPresets = 0
    var eventWork = 0
    var freezeScheduled = false
    var moveReminder = false
}

struct AuditItem: Equatable {
    var id: String
    var used: Bool
    var titleAr: String, titleEn: String
    var howAr: String, howEn: String

    var json: JSONValue {
        ["id": .string(id), "used": .bool(used), "feature": .string(titleAr), "feature_en": .string(titleEn),
         "how_to": .string(howAr), "how_to_en": .string(howEn)]
    }
}

enum FeatureAudit {
    static func run(_ f: AuditFacts) -> [AuditItem] {
        func item(_ id: String, _ used: Bool, _ ta: String, _ te: String, _ ha: String, _ he: String) -> AuditItem {
            AuditItem(id: id, used: used, titleAr: ta, titleEn: te, howAr: ha, howEn: he)
        }
        return [
            item("tracking", f.trackingOn, "تسجيل النشاط", "Activity tracking",
                 "الإعدادات › التتبع › فعّل «تسجيل النشاط».", "Settings › Tracking › turn on «Track activity»."),
            item("prayer_source", f.prayerSourceSet && f.prayerDaysLeft > 0, "مواقيت الصلاة", "Prayer times",
                 "الصلاة › «إعداد المواقيت»: اختر بلدك ومدينتك أو ارفع ملف الشهر.", "Prayer › «Set up times»: pick your country and city, or upload the month's file."),
            item("prayer_calendar", f.prayerCalendarEvents, "الصلوات في التقويم", "Prayers in your calendar",
                 "الصلاة › اختر تقويمًا تُكتب فيه الصلوات، فتظهر مواعيدها في تقويمك.", "Prayer › choose a calendar to write the prayers to, so they show in your calendar."),
            item("calendar", f.calendarAccess, "الوصول إلى التقويم", "Calendar access",
                 "الإعدادات › الأذونات › التقويم: اسمح، فتظهر مشاريعك وأحداثك.", "Settings › Permissions › Calendars: allow, so your projects and events show up."),
            item("accessibility", f.accessibility, "عناوين النوافذ (تسهيلات الاستخدام)", "Window titles (Accessibility)",
                 "الإعدادات › الأذونات › تسهيلات الاستخدام: تعرف التقارير على أي ملف أو صفحة كنت.", "Settings › Permissions › Accessibility: reports then know which file or page you were on."),
            item("notifications", f.notifications, "الإشعارات", "Notifications",
                 "الإعدادات › الأذونات › الإشعارات: لتصلك الأذان والاستعداد وتنبيهات التركيز.", "Settings › Permissions › Notifications: for the adhan, get-ready and focus alerts."),
            item("blocking_service", f.blockingServiceInstalled, "خدمة حظر المواقع", "Website-blocking service",
                 "الحظر › «ثبّت خدمة الحظر» (كلمة سر الماك مرة واحدة) لتُحظر المواقع في كل المتصفحات.", "Blocks › «Install the blocking service» (Mac password once) so sites are blocked in every browser."),
            item("extension", f.extensionConnected, "إضافة المتصفح", "Browser extension",
                 "الحظر › «إضافة المتصفح»: حمّلها في Brave/Chrome لحظر أجزاء من المواقع مثل Reels وShorts.", "Blocks › «Browser extension»: load it in Brave/Chrome to block parts of sites like Reels and Shorts."),
            item("block_lists", f.blockLists > 0, "قوائم الحظر", "Block lists",
                 "الحظر › «حظر جديد»: أضف المواقع والتطبيقات، واختر جدولًا وقفلًا.", "Blocks › «New block»: add sites and apps, pick a schedule and a lock."),
            item("locks", f.lockedLists > 0, "أقفال الحظر", "Block locks",
                 "في محرر الحظر › تبويب القفل: مؤقت أو نص عشوائي أو حتى إعادة التشغيل، فلا تستسلم بسهولة.", "Block editor › Lock tab: a timer, random text or until restart, so you don't give in easily."),
            item("focus_sessions", f.focusSessionsThisWeek > 0, "جلسات التركيز", "Focus sessions",
                 "جلسات التركيز › «ابدأ جلسة»: اكتب ما ستعمل عليه والمدة وقائمة الحظر.", "Focus sessions › «Start a session»: what you'll work on, how long, and the block list."),
            item("session_review", f.reviewedSessionsThisWeek > 0, "مراجعة الجلسة", "Session review",
                 "في نهاية كل جلسة قيّمها واكتب ملاحظة، لتعرف ما يشتتك.", "At the end of each session rate it and add a note, to learn what distracts you."),
            item("work_presets", f.workPresets > 0 || f.eventWork > 0, "تعريف العمل للأحداث", "Work definitions",
                 "عند بدء جلسة حدّد «ما يُعتبر عملًا» واحفظه، أو اربطه بحدث في التقويم ليبدأ تلقائيًا.", "When starting a session set «what counts as work» and save it, or attach it to a calendar event so it starts by itself."),
            item("tasks", f.tasks > 0, "المهام", "Tasks",
                 "المهام › «مهمة جديدة»، أو استورد قاعدة Notion بصيغة CSV.", "Tasks › «New task», or import a Notion database as CSV."),
            item("reports", f.reportsViewed, "التقارير", "Reports",
                 "التقارير: نسبة تركيزك ووقت الجهاز وأكثر ما يشتتك، لليوم أو الأسبوع.", "Reports: your focus %, device time and top distractions, for the day or the week."),
            item("daily_report", f.dailyReport, "تقرير نهاية اليوم", "End-of-day report",
                 "الإعدادات › يومك والتقارير › «تقرير يومي في نهاية اليوم».", "Settings › Your day and reports › «Daily report at the end of the day»."),
            item("away", f.askWhenBack, "ماذا فعلت أثناء غيابك؟", "What did you do while away?",
                 "الإعدادات › التتبع › «اسألني عمّا فعلته عند عودتي».", "Settings › Tracking › «Ask me what I did when I come back»."),
            item("iphone_sync", f.iPhoneSync, "المزامنة مع الآيفون", "iPhone sync",
                 "الإعدادات › المزامنة مع الآيفون › «ربط آيفون» عبر Wi-Fi، أو مجلد iCloud Drive.", "Settings › iPhone sync › «Pair an iPhone» over Wi-Fi, or an iCloud Drive folder."),
            item("freeze", f.freezeScheduled, "تجميد الجهاز", "Freeze the Mac",
                 "الحظر › «تجميد الجهاز»: جدول يغطي الشاشة في أوقات الراحة أو النوم.", "Blocks › «Freeze the Mac»: a schedule that covers the screen at rest or bedtime."),
            item("move_reminder", f.moveReminder, "تذكير الحركة", "Move reminder",
                 "الإعدادات › يومك والتقارير › «ذكّرني بالحركة بعد جلوس طويل».", "Settings › Your day and reports › «Remind me to move after sitting long»."),
        ]
    }

    static func result(_ f: AuditFacts) -> JSONValue {
        let items = run(f)
        let unused = items.filter { !$0.used }
        return ["used_count": .num(items.count - unused.count), "total": .num(items.count),
                "unused": .array(unused.map(\.json)), "used": .array(items.filter(\.used).map { .string($0.titleAr) })]
    }
}

extension AuditFacts {
    /// Reads what can be read without the stores (also works from the `--mcp` process).
    static func gather(tasks: [TaskItem], blocks: [BlockList], sessions: [FocusSession], prayers: PrayerStore,
                       now: Date = Date()) -> AuditFacts {
        let d = UserDefaults.standard
        let folder = PrayerStore.defaultFolder
        var f = AuditFacts()
        f.prayerSourceSet = PrayerSource.current != nil || !prayers.months.isEmpty
        f.prayerDaysLeft = prayers.covers(now) ? max(1, prayers.daysCovered(from: now)) : 0
        f.prayerCalendarEvents = prayers.settings.calendarID != nil
        f.calendarAccess = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        f.accessibility = AXIsProcessTrusted()
        f.blockingServiceInstalled = FileManager.default.fileExists(atPath: BlockerService.plistPath)
        f.extensionConnected = (d.object(forKey: "extensionLastSeen") as? Date).map { now.timeIntervalSince($0) < 14 * 86_400 } ?? false
        let lists = blocks.filter { !BlockList.isQuickFocus($0) }
        f.blockLists = lists.count
        f.blockListsEnabled = lists.filter(\.enabled).count
        f.lockedLists = lists.filter { $0.lock.kind != .none }.count
        let weekAgo = now.addingTimeInterval(-7 * 86_400)
        let week = sessions.filter { $0.start >= weekAgo }
        f.focusSessionsThisWeek = week.count
        f.reviewedSessionsThisWeek = week.filter { $0.rating != nil || !$0.note.isEmpty }.count
        f.tasks = tasks.count
        f.openTasks = tasks.filter { $0.status.isOpen }.count
        f.iPhoneSync = (d.data(forKey: "lan.devices").map { $0.count > 2 } ?? false) || d.string(forKey: "sync.folderPath") != nil
        f.notifications = [UNAuthorizationStatus.authorized.rawValue, UNAuthorizationStatus.provisional.rawValue]
            .contains(d.integer(forKey: "debug.notifStatus")) && d.object(forKey: "debug.notifStatus") != nil
        f.reportsViewed = (d.object(forKey: "assistant.reportsViewedAt") as? Date).map { now.timeIntervalSince($0) < 30 * 86_400 } ?? false
        f.dailyReport = DailyReport.dailyOn
        f.trackingOn = !d.bool(forKey: "trackingPaused")
        f.askWhenBack = d.object(forKey: "askWhenBack") as? Bool ?? true
        f.workPresets = (try? Data(contentsOf: folder.appendingPathComponent("work-presets.json")))
            .flatMap { try? JSONDecoder().decode([WorkPreset].self, from: $0) }?.count ?? 0
        f.eventWork = FileManager.default.fileExists(atPath: folder.appendingPathComponent("event-work.json").path) ? 1 : 0
        f.freezeScheduled = (try? Data(contentsOf: folder.appendingPathComponent("freeze.json")))
            .flatMap { try? JSONDecoder().decode(FreezePlan.self, from: $0) }?.scheduleOn ?? false
        f.moveReminder = Wellbeing.moveReminderOn
        return f
    }
}
