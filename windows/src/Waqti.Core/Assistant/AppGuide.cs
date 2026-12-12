using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;

namespace Waqti.Core.Assistant;

public sealed record GuideText(string Title, string Place, string What, string How);
public sealed record GuideEntry(string Id, string Keywords, GuideText Ar, GuideText En);

/// <summary>The app map («دليل وقتي») for Windows: every screen, feature and setting, in Arabic and English (the Mac's
/// AppGuide with Windows wording). Served as the MCP resource waqti://guide, answered by app_guide, and put in the
/// assistant's system prompt.</summary>
public static class AppGuide
{
    private static GuideEntry E(string id, string keywords, (string, string, string, string) ar, (string, string, string, string) en) =>
        new(id, keywords, new GuideText(ar.Item1, ar.Item2, ar.Item3, ar.Item4), new GuideText(en.Item1, en.Item2, en.Item3, en.Item4));

    public static readonly IReadOnlyList<GuideEntry> Entries = new[]
    {
        E("sidebar", "شريط جانبي اقسام sidebar sections navigation",
          ("أقسام وقتي", "الشريط الجانبي للنافذة الرئيسية", "المهام، المساعد، ثم «التتبع» (النشاطات، جلسات التركيز، الإحصائيات، التقارير)، ثم «التحكم» (الحظر، التقويم، الصلاة)، ثم المشاريع من تقاويمك، والإعدادات. في الأسفل: الصلاة القادمة ووقت الاستعداد. أيقونة وقتي بجانب الساعة تعرض الصلاة القادمة والجلسة الجارية.", "اضغط أي قسم لفتحه. اضغط مشروعًا لترى نشاطات ذلك المشروع فقط."),
          ("Waqti's sections", "Main window sidebar", "Tasks, Assistant, then «Tracking» (Activities, Focus sessions, Stats, Reports), «Control» (Blocks, Calendar, Prayer), projects from your calendars, and Settings. At the bottom: the next prayer and the get-ready time. Waqti's icon next to the clock shows the next prayer and the running session.", "Click a section to open it. Click a project to see only its activities.")),
        E("tasks", "مهام مهمة task todo notion قاعدة بيانات board لوحة جدول",
          ("المهام", "الشريط الجانبي › المهام", "قاعدة مهام مثل Notion: الحالة (Not started، In progress، مؤجل، Done)، الموعد، المشروع، وصفحة لكل مهمة فيها نص وقائمة تحقق ومهام فرعية. عروض محفوظة: قائمة أو جدول أو لوحة.", "«جديد» لمهمة جديدة (أو من قالب). افتح المهمة لتكتب تفاصيلها. «تصفية» و«ترتيب» في الأعلى، ويمكن حفظ العرض. اسحب مهمة فوق أخرى أو استخدم «إضافة مهمة فرعية»."),
          ("Tasks", "Sidebar › Tasks", "A Notion-like task database: status (Not started, In progress, Postponed, Done), due date, project, and a page per task with text, a checklist and sub-tasks. Saved views: list, table or board.", "«New» adds a task (or from a template). Open a task to write its details. «Filter» and «Sort» at the top; views can be saved. Drag a task onto another or use «Add sub-task».")),
        E("tasks_import", "notion csv استيراد import",
          ("استيراد مهام Notion", "المهام › قائمة «جديد» › «استيراد من Notion (CSV)…»", "ينقل قاعدة مهام Notion إلى وقتي (العنوان، الحالة، الموعد، المشروع).", "في Notion: ⋯ › Export › Markdown & CSV، ثم اختر ملف CSV في وقتي."),
          ("Import Notion tasks", "Tasks › «New» menu › «Import from Notion (CSV)…»", "Brings a Notion task database into Waqti (title, status, due date, project).", "In Notion: ⋯ › Export › Markdown & CSV, then pick the CSV file in Waqti.")),
        E("activities", "نشاطات نشاط تتبع تايملاين timeline activity tracking مشتت تشتت عمل",
          ("النشاطات", "الشريط الجانبي › التتبع › النشاطات", "خط زمني ليومك: كل تطبيق وموقع ونافذة استخدمتها ومتى، والوقت بعيدًا عن الجهاز، وأحداث تقويمك (روابط iCal) فوقه.", "حدّد فترة بالسحب على الخط الزمني ثم «كل هذه الفترة تشتت» أو اجعلها عملًا، فتُصحّح التقارير. يعمل التتبع على ويندوز دون أي إذن؛ وتسجيل عنوان الصفحة في المتصفح من الإعدادات › التتبع."),
          ("Activities", "Sidebar › Tracking › Activities", "A timeline of your day: every app, site and window you used and when, time away from the PC, and your calendar events (iCal links) above it.", "Drag over the timeline to select a period, then mark it as distraction or work so the reports are corrected. Tracking needs no permission on Windows; recording page addresses is in Settings › Tracking.")),
        E("away", "غياب بعيد عودة away came back ماذا فعلت",
          ("ماذا فعلت أثناء غيابك؟", "يظهر تلقائيًا عند عودتك إلى الجهاز؛ الإعدادات › التتبع", "نافذة صغيرة تسألك ماذا فعلت (صلاة، أكل، رياضة…)، فيُحسب وقتك بعيدًا عن الجهاز. صلاة في وقتها تُسجَّل في سجل الصلاة.", "اختر نشاطًا أو أكثر واكتب ملاحظة إن أردت. لإيقافه: الإعدادات › التتبع › «اسألني عمّا فعلته عند عودتي»."),
          ("What did you do while away?", "Opens by itself when you come back; Settings › Tracking", "A small window asks what you did (prayer, food, sport…), so time away is counted. A prayer on time is logged in the prayer log.", "Pick one or more activities and add a note if you like. To stop it: Settings › Tracking › «Ask me what I did when I come back».")),
        E("sessions", "جلسة جلسات تركيز focus session pomodoro بومودورو ابدأ",
          ("جلسات التركيز", "الشريط الجانبي › جلسات التركيز، أو أيقونة وقتي بجانب الساعة › «ابدأ جلسة تركيز…»، أو من أي مهمة", "تكتب ما ستعمل عليه والمدة وما يُعتبر عملًا (تطبيقات ومواقع وكلمات)، ويحظر وقتي المشتتات حسب «قائمة الحظر» التي تختارها. في النهاية تقرير: نسبة التركيز، ما شتّتك، وتقييمك.", "«ابدأ جلسة» › اكتب «ماذا ستنجز؟» › اختر المدة (أو «حتى ساعة معينة») › اختر قائمة الحظر › «ابدأ الجلسة». تتوقف الجلسة تلقائيًا للصلاة ثم تكمل بـ«استئناف». «إنهاء الجلسة» يفتح المراجعة."),
          ("Focus sessions", "Sidebar › Focus sessions, the Waqti icon next to the clock › «Start a focus session…», or from any task", "You write what you'll work on, how long, and what counts as work (apps, sites, words); Waqti blocks distractions from the block list you pick. At the end: focus %, what distracted you, and your rating.", "«Start a session» › «What will you get done?» › duration (or «until a time») › block list › «Start». The session pauses for prayer and continues with «Resume». «End session» opens the review.")),
        E("event_work", "حدث تقويم جلسة تلقائية event work",
          ("جلسة تلقائية لحدث في التقويم", "التقويم › اضغط حدثًا › «احجب المشتتات أثناء هذا الحدث»", "على الماك فقط الآن: تربط تعريف العمل بحدث فتبدأ جلسة تركيز وحدها. في ويندوز: اجعل قائمة حظر تعمل «من التقويم» أثناء أحداث تقويم تختاره.", "افتح الحدث، حدّد تطبيقات ومواقع العمل، واختر «هذا الحدث فقط» أو «كل الأحداث بنفس الاسم»."),
          ("Automatic session for a calendar event", "Calendar › click an event › «Block distractions during this event»", "Mac only for now: attaches a work definition to an event so a session starts by itself. On Windows: set a block list's schedule to «From calendar» for the calendars you pick.", "Open the event, choose the work apps and sites, and pick «This event only» or «All events with the same name».")),
        E("stats", "احصائيات إحصائيات stats تطبيقات ساعات",
          ("الإحصائيات", "الشريط الجانبي › التتبع › الإحصائيات", "الوقت لكل تطبيق، الوقت في كل يوم مقسّمًا حسب التطبيق، أكثر ساعات اليوم نشاطًا، وأطول جلسة متواصلة.", "اختر الفترة من الأعلى (اليوم، الأسبوع، الشهر أو من/إلى)."),
          ("Stats", "Sidebar › Tracking › Stats", "Time per app, time per day split by app, your busiest hours, and the longest continuous stretch.", "Pick the period at the top (day, week, month or from/to).")),
        E("reports", "تقارير تقرير report focus تركيز نسبة اسبوع week عافية wellbeing",
          ("التقارير", "الشريط الجانبي › التتبع › التقارير", "تقرير الفترة: وقت الجهاز، نسبة التركيز في الجلسات، المشتتات، المهام المنجزة، الصلوات في وقتها، الاتجاهات («هل تتطور؟»)، وبطاقة «العافية» (الحركة وأطول جلوس والسهر).", "اختر يومًا أو أسبوعًا أو شهرًا أو ربعًا أو سنة. «تصدير» يحفظه CSV أو HTML."),
          ("Reports", "Sidebar › Tracking › Reports", "The period report: device time, focus % in sessions, distractions, tasks done, prayers on time, trends («Are you improving?»), and the «Wellbeing» card (movement, longest sitting, late nights).", "Pick a day, week, month, quarter or year. «Export» saves it as CSV or HTML.")),
        E("blocks", "حظر حجب block blocking مواقع تطبيقات قائمة cold turkey",
          ("الحظر", "الشريط الجانبي › التحكم › الحظر", "قوائم حظر مثل Cold Turkey: لكل قائمة مواقع وصفحات واستثناءات وتطبيقات وكلمات، وجدول، واستراحة، وقفل. بطاقة لكل قائمة بمفتاح تشغيل وحالتها الآن.", "«حظر جديد» › تبويبات المحرر: المواقع، التطبيقات، الجدول، الاستراحة، القفل › «حفظ». شغّلها بالمفتاح الكبير على البطاقة. «قوائم جاهزة» تضيف التواصل الاجتماعي أو الفيديو أو الأخبار…"),
          ("Blocks", "Sidebar › Control › Blocks", "Cold Turkey-like block lists: each has sites, pages, exceptions, apps and words, a schedule, a break and a lock. One card per list with a big switch and its live status.", "«New block» › editor tabs: Sites, Apps, Schedule, Break, Lock › «Save». Turn it on with the card's big switch. «Ready lists» adds social media, video, news…")),
        E("block_sites", "مواقع صفحة استثناء reels shorts instagram youtube كلمات محظورة",
          ("المواقع والصفحات والاستثناءات", "محرر الحظر › تبويب المواقع", "تحظر موقعًا كاملًا (instagram.com) أو صفحة منه (instagram.com/reels)، وتسمح بصفحات داخل موقع محظور (استثناءات). «احظر الإنترنت كله إلا…» يحظر كل شيء إلا الاستثناءات. الكلمات المحظورة تحظر أي صفحة أو نافذة فيها الكلمة.", "اكتب العنوان في «محظور» أو «مسموح». «قواعد Instagram وYouTube…» تختار Reels وShorts والاقتراحات بنقرة. حظر الصفحات والاستثناءات يحتاج إضافة المتصفح."),
          ("Sites, pages and exceptions", "Block editor › Sites tab", "Block a whole site (instagram.com) or one part (instagram.com/reels), and allow pages inside a blocked site (exceptions). «Block the whole internet except…» blocks everything but the exceptions. Blocked words block any page or window containing them.", "Type the address under Blocked or Allowed. «Instagram and YouTube rules…» picks Reels, Shorts and recommendations in one click. Page rules and exceptions need the browser extension.")),
        E("block_schedule", "جدول اوقات أسبوعي schedule weekly calendar تقويم",
          ("جدول الحظر", "محرر الحظر › تبويب الجدول", "دائم، أو جدول أسبوعي (شبكة 7 أيام × 24 ساعة بخطوات نصف ساعة)، أو «من التقويم» أثناء أحداث تقاويم تختارها.", "اسحب على الشبكة لتلوين الأوقات. «نسخ الأحد إلى كل الأيام» يسرّع العمل."),
          ("Block schedule", "Block editor › Schedule tab", "Always, a weekly grid (7 days × 24 h in half-hour steps), or «From calendar» during events of calendars you choose.", "Drag over the grid to paint times. «Copy Sunday to every day» saves time.")),
        E("block_break", "استراحة بومودورو break pomodoro allowance مسموح",
          ("الاستراحة", "محرر الحظر › تبويب الاستراحة", "بدون، أو بومودورو (عمل ثم استراحة يتوقف فيها الحظر)، أو دقائق مسموحة في اليوم. وإيقاف مؤقت عند كل أذان إن أردت.", "اختر النوع والدقائق."),
          ("Breaks", "Block editor › Break tab", "None, Pomodoro (work then a break where the block pauses), or allowed minutes per day. Optionally a pause at each adhan.", "Pick the kind and the minutes.")),
        E("block_lock", "قفل lock مقفل timer نص عشوائي restart إعادة تشغيل delay مهلة",
          ("أقفال الحظر", "محرر الحظر › تبويب القفل", "بدون قفل؛ مؤقت (حتى وقت تختاره)؛ نص عشوائي تكتبه بيدك؛ نطاق ساعات يُسمح فيه التعديل؛ مهلة بعد طلب الفتح؛ حتى إعادة التشغيل. القائمة المقفلة تقبل الإضافة فقط، ولا يمكن إيقافها أو تخفيفها، وتبقيها خدمة الحظر حتى لو أُغلق وقتي.", "اختر القفل ثم «حفظ». لفتح نص عشوائي: «اكتب النص لفتح القفل». للمهلة: «اطلب فتح القفل»."),
          ("Block locks", "Block editor › Lock tab", "No lock; timer (until a time); random text typed by hand; a range of hours when edits are allowed; a delay after asking to unlock; until restart. A locked list only accepts additions: it can't be switched off or loosened, and the blocking service keeps it even if Waqti is closed.", "Pick the lock and «Save». Random text: «Type the text to unlock». Delay: «Request unlock».")),
        E("block_ai", "ذكاء اصطناعي ملف json قائمة prompt تصدير استيراد",
          ("قائمة حظر بمساعدة الذكاء الاصطناعي", "الحظر › «أنشئ قائمة بمساعدة الذكاء الاصطناعي»، و«تصدير ملف…» على البطاقة", "ينسخ طلبًا جاهزًا تعطيه لأي ذكاء اصطناعي فيصنع ملف قائمة ‎.json تستورده. ويمكن تصدير أي قائمة ملفًا.", "انسخ الطلب، الصق النتيجة في ملف، ثم استورده. أو اطلب من «المساعد» داخل وقتي أن ينشئها مباشرة."),
          ("Block list with AI", "Blocks › «Create a list with AI», and «Export file…» on a card", "Copies a ready prompt for any AI that produces a .json list file to import. Any list can be exported as a file.", "Copy the prompt, save the answer as a file, import it. Or ask Waqti's «Assistant» to create it directly.")),
        E("blocking_service", "خدمة الحظر service hosts كلمة السر password",
          ("خدمة حظر المواقع", "الحظر › «تثبيت خدمة الحظر»", "خدمة صغيرة في Windows (مهمة مجدولة) تحظر المواقع في كل المتصفحات (ملف hosts) وتغلق البرامج المحظورة، وتبقي الأقفال حتى لو أُغلق وقتي.", "اضغط «تثبيت خدمة الحظر» ووافق على طلب المسؤول (UAC) مرة واحدة. «أعد تثبيت خدمة الحظر» يظهر إذا توقفت أو كانت قديمة."),
          ("Website-blocking service", "Blocks › «Install the blocking service»", "A small Windows service (scheduled task) that blocks sites in every browser (hosts file), closes blocked programs, and keeps locks even if Waqti is closed.", "Click «Install the blocking service» and approve the administrator prompt (UAC) once. «Reinstall the blocking service» shows if it stopped or is outdated.")),
        E("extension", "إضافة المتصفح extension brave chrome edge",
          ("إضافة المتصفح", "الحظر › إضافة المتصفح › «طريقة التثبيت»", "إضافة لـ Brave وChrome وEdge تحظر صفحات محددة (Reels، Shorts)، وتسمح بالاستثناءات، وتخفي الاقتراحات. تتكلم مع وقتي على جهازك فقط (127.0.0.1).", "افتح صفحة الإضافات › فعّل وضع المطوّر › «تحميل غير مُعبّأ» › اختر مجلد الإضافة الذي يفتحه وقتي."),
          ("Browser extension", "Blocks › Browser extension › «How to install»", "An extension for Brave, Chrome and Edge that blocks specific pages (Reels, Shorts), allows exceptions and hides recommendations. It only talks to Waqti on your PC (127.0.0.1).", "Open the extensions page › Developer mode › «Load unpacked» › pick the folder Waqti opens.")),
        E("freeze", "تجميد freeze شاشة",
          ("تجميد الجهاز", "الحظر › تجميد الجهاز", "يغطي الشاشة بعدّ تنازلي فلا تستخدم الجهاز إلا التطبيقات المسموحة. يدوي («جمّد الجهاز … دقيقة»)، أو بجدول، أو بعد كل أذان.", "اختر المدة واضغط «جمّد»، أو فعّل الجدول. أضف التطبيقات المسموحة."),
          ("Freeze the PC", "Blocks › Freeze", "Covers the screen with a countdown so only the allowed apps can be used. Manual («Freeze for … minutes»), scheduled, or after each adhan.", "Pick the length and «Freeze», or turn on the schedule. Add allowed apps.")),
        E("quick_block", "حظر سريع quick focus menubar شريط القائمة",
          ("الحظر السريع وأيقونة وقتي", "أيقونة وقتي بجانب الساعة في شريط المهام", "الصلاة القادمة، الجلسة الجارية، «حظر سريع» لمدة تختارها مع قفل مؤقت، ووقت الجهاز اليوم.", "اضغط أيقونة وقتي بجانب الساعة بالزر الأيمن."),
          ("Quick block and the tray icon", "Waqti's icon next to the clock in the taskbar", "The next prayer, the running session, «Quick block» for a chosen time with a timer lock, and today's device time.", "Right-click Waqti's icon next to the clock.")),
        E("calendar", "تقويم calendar أحداث google outlook",
          ("التقويم", "الشريط الجانبي › التحكم › التقويم", "تقويمك من Google أو أي تقويم برابط iCal (للقراءة الآن) مع نشاطك على الجهاز فوق كل حدث، وأوقات الحظر ومواقيت الصلاة. كل تقويم يصبح مشروعًا.", "«إضافة تقويم برابط iCal»: في Google Calendar › الإعدادات › تقويمك › «العنوان السري بتنسيق iCal»، انسخه والصقه."),
          ("Calendar", "Sidebar › Control › Calendar", "Your Google calendar or any calendar by iCal link (read-only for now) with your activity over each event, block times and prayer times. Each calendar becomes a project.", "«Add a calendar by iCal link»: in Google Calendar › Settings › your calendar › «Secret address in iCal format», copy and paste it.")),
        E("prayer", "صلاة مواقيت prayer adhan أذان استعداد",
          ("الصلاة", "الشريط الجانبي › التحكم › الصلاة", "مواقيت مدينتك الرسمية كل شهر، الصلاة القادمة، وقت الاستعداد قبل الأذان، تذكير الصلاة، وسجل الصلاة.", "أول مرة: «إعداد المواقيت». المغرب وسنغافورة وماليزيا تلقائيًا؛ غيرها بملف الشهر الرسمي (دليل من 3 خطوات)."),
          ("Prayer", "Sidebar › Control › Prayer", "Your city's official monthly times, the next prayer, get-ready time before the adhan, the prayer reminder, and the prayer log.", "First time: «Set up times». Morocco, Singapore and Malaysia are automatic; elsewhere upload the official monthly file (3-step guide).")),
        E("prayer_log", "سجل الصلاة صليت متأخر لم أصل prayer log",
          ("سجل الصلاة", "الصلاة › سجل الصلاة", "يقدّر وقتي هل قمت عن الجهاز بعد الأذان، وتصحّح أنت: «صلّيتها في وقتها»، «صلّيتها متأخرًا»، «لم أصلِّها».", "اضغط الصلاة في السجل واختر."),
          ("Prayer log", "Prayer › Prayer log", "Waqti estimates whether you left the PC after the adhan; you correct it: on time, late, or missed.", "Click a prayer in the log and choose.")),
        E("prayer_first", "الصلاة أولا توقف الجلسة pause prayer",
          ("الصلاة أولًا", "تلقائي في الجلسات والحظر السريع", "عند وقت الاستعداد تتوقف الجلسة أو الحظر السريع ويُحفظ الوقت المتبقي، ثم «استئناف» بعد الصلاة.", "لا شيء تفعله؛ مدة الاستعداد في الإعدادات (الاستعداد قبل الأذان)."),
          ("Prayer first", "Automatic in sessions and quick block", "At the get-ready time the session or quick block pauses and keeps the time left; «Resume» after the prayer.", "Nothing to do; the get-ready length is a setting.")),
        E("settings", "اعدادات إعدادات settings لغة language أذونات permissions",
          ("الإعدادات", "الشريط الجانبي › الإعدادات", "اللغة (العربية، English، Français، Español)، المساعد الذكي، التتبع، الأصوات، التشغيل مع Windows، التحديثات، خطوات الإعداد، الخصوصية.", "افتح الإعدادات واختر القسم."),
          ("Settings", "Sidebar › Settings", "Language (Arabic, English, French, Spanish), AI assistant, tracking, sounds, start with Windows, updates, setup steps, privacy.", "Open Settings and pick the section.")),
        E("day_reports", "يومي تقرير يومي أسبوعي نوم حركة bedtime move reminder",
          ("يومك والتقارير", "على الماك فقط الآن", "تقرير يومي وأسبوعي كإشعار وتذكير الحركة متاحة في نسخة الماك. في ويندوز: افتح «التقارير» متى شئت.", "الشريط الجانبي › التقارير."),
          ("Your day and reports", "Mac only for now", "Daily and weekly report notifications and the move reminder are in the PC version. On Windows: open «Reports» whenever you like.", "Sidebar › Reports.")),
        E("iphone", "آيفون ايفون iphone مزامنة sync wifi icloud tailscale",
          ("المزامنة مع الآيفون", "غير متاحة في ويندوز بعد", "المزامنة مع تطبيق الآيفون متاحة في نسخة الماك فقط الآن. ملفات وقتي على ويندوز بنفس صيغة الماك، فيمكن نقلها بينهما.", "انسخ ملفات المجلد %APPDATA%\\Waqt إلى الماك أو منه."),
          ("iPhone sync", "Not on Windows yet", "Syncing with the iPhone app is in the PC version only for now. Waqti's files on Windows use the PC's format, so they can be copied between the two.", "Copy the files in %APPDATA%\\Waqt to or from the PC.")),
        E("updates", "تحديث updates جديد",
          ("التحديثات", "الإعدادات › التحديثات", "يفحص وقتي التحديثات من GitHub ويثبتها بضغطة «تحديث الآن». «ما الجديد» يعرض التغييرات.", "فعّل الفحص التلقائي أو اضغط «ما الجديد»."),
          ("Updates", "Settings › Updates", "Waqti checks GitHub for updates and installs them with «Update now». «What's new» lists the changes.", "Turn on automatic checks or click «What's new».")),
        E("assistant", "مساعد ذكاء اصطناعي assistant ai claude chatgpt gemini ollama مفتاح key",
          ("المساعد", "الشريط الجانبي › المساعد؛ الإعدادات › المساعد الذكي", "محادثة داخل وقتي تنفّذ طلباتك: مهام، جلسات، قوائم حظر، صلاة، تقارير. تختار المزوّد: Claude أو ChatGPT أو Gemini بمفتاحك، أو نموذج محلي عبر Ollama. يسألك قبل أي قفل أو حذف.", "الإعدادات › المساعد الذكي › اختر المزوّد والصق مفتاحك (يُحفظ في ملف على جهازك فقط). ثم اكتب في «المساعد» أو اضغط سؤالًا جاهزًا."),
          ("Assistant", "Sidebar › Assistant; Settings › AI assistant", "A chat inside Waqti that does what you ask: tasks, sessions, block lists, prayer, reports. Pick the provider: Claude, ChatGPT or Gemini with your own key, or a local model through Ollama. It asks before any lock or removal.", "Settings › AI assistant › pick the provider and paste your key (kept in a file on your PC only). Then type in «Assistant» or click a ready question.")),
        E("mcp", "mcp claude desktop claude code ربط connect",
          ("التحكم بوقتي من Claude", "الإعدادات › المساعد الذكي › «اربط بـ Claude Desktop» أو أمر Claude Code", "خادم MCP محلي داخل وقتي، فيتحكم Claude في وقتي من الشات: مهام، جلسات، حظر، تقارير. يعمل على جهازك فقط.", "اضغط «اربط بـ Claude Desktop» ثم أعد تشغيل Claude Desktop. أو انسخ أمر Claude Code والصقه في الطرفية (PowerShell)."),
          ("Control Waqti from Claude", "Settings › AI assistant › «Connect to Claude Desktop» or «Connect to Claude Code»", "A local MCP server in Waqti so Claude controls it from chat: tasks, sessions, blocks, reports. Runs on your PC only.", "Click «Connect to Claude Desktop» then restart Claude Desktop. Or copy the Claude Code command into a terminal (PowerShell).")),
        E("privacy", "خصوصية privacy بيانات data",
          ("الخصوصية والبيانات", "الإعدادات › الخصوصية", "كل البيانات على جهازك في ‎%APPDATA%\\Waqt. لا خادم ولا حساب. المساعد يرسل محادثتك فقط إلى المزوّد الذي تختاره أنت، أو لا شيء مع Ollama.", "احذف المجلد أو انسخه احتياطيًا متى شئت."),
          ("Privacy and data", "Settings › Privacy", "All data stays on your PC in %APPDATA%\\Waqt. No server, no account. The assistant sends your chat only to the provider you choose, or nothing with Ollama.", "Back up or delete the folder whenever you like.")),
        };

    public static string Markdown()
    {
        var sb = new System.Text.StringBuilder("# دليل وقتي · Waqti guide (Windows)\n");
        foreach (var x in Entries)
        {
            sb.Append($"\n## {x.Ar.Title} · {x.En.Title}\n");
            sb.Append($"- المكان: {x.Ar.Place}\n- ما هو: {x.Ar.What}\n- الطريقة: {x.Ar.How}\n");
            sb.Append($"- Where: {x.En.Place}\n- What: {x.En.What}\n- How: {x.En.How}\n");
        }
        return sb.ToString();
    }

    /// <summary>Short version for the system prompt (Arabic only, fewer tokens).</summary>
    public static string Compact() => string.Join("\n", Entries.Select(x => $"• {x.Ar.Title} — {x.Ar.Place}: {x.Ar.What} الطريقة: {x.Ar.How}"));

    private static readonly HashSet<string> Stop = new() { "كيف", "اسوي", "اعمل", "ماذا", "هل", "في", "من", "على", "الى", "عن", "ما", "او", "لي", "how", "do", "the", "to", "a", "i", "in", "of", "what", "is", "can", "my" };

    /// <summary>Lower-case words with Arabic letters unified (أإآ→ا، ة→ه، ى→ي) and «ال» removed.</summary>
    public static List<string> Tokens(string s)
    {
        var t = s.ToLowerInvariant();
        foreach (var (a, b) in new[] { ("أ", "ا"), ("إ", "ا"), ("آ", "ا"), ("ة", "ه"), ("ى", "ي"), ("ـ", "") }) t = t.Replace(a, b);
        t = new string(t.Where(c => c < '\u064B' || c > '\u0652').ToArray());
        var words = new List<string>();
        var cur = new System.Text.StringBuilder();
        void Flush()
        {
            if (cur.Length == 0) return;
            var w = cur.ToString(); cur.Clear();
            if (w.StartsWith("وال") && w.Length > 4) w = w[3..]; else if (w.StartsWith("ال") && w.Length > 3) w = w[2..];
            words.Add(w);
        }
        foreach (var c in t) { if (char.IsLetterOrDigit(c)) cur.Append(c); else Flush(); }
        Flush();
        return words;
    }

    /// <summary>Best entries for a question («كيف أحظر الريلز؟»).</summary>
    public static List<GuideEntry> Search(string question, int limit = 3)
    {
        var words = Tokens(question).Where(w => w.Length >= 2 && !Stop.Contains(w)).ToHashSet();
        if (words.Count == 0) return Entries.Take(limit).ToList();
        var scored = Entries.Select(x =>
        {
            var strong = Tokens(x.Ar.Title + " " + x.En.Title + " " + x.Keywords).ToHashSet();
            var weak = Tokens(string.Join(" ", x.Ar.Place, x.Ar.What, x.Ar.How, x.En.Place, x.En.What, x.En.How)).ToHashSet();
            int s = 0;
            foreach (var w in words)
            {
                if (strong.Contains(w)) s += 3;
                else if (strong.Any(z => z.StartsWith(w) || (w.StartsWith(z) && z.Length >= 3))) s += 2;
                if (weak.Contains(w)) s += 1;
            }
            return (x, s);
        }).ToList();
        var hits = scored.Where(p => p.s > 0).OrderByDescending(p => p.s).Take(limit).Select(p => p.x).ToList();
        return hits.Count == 0 ? Entries.Take(limit).ToList() : hits;
    }

    public static JsonObject Answer(string question) => J.Obj(("question", question),
        ("matches", J.Arr(Search(question).Select(x => (JsonNode?)J.Obj(("id", x.Id), ("title", x.Ar.Title), ("where", x.Ar.Place), ("what", x.Ar.What),
            ("how", x.Ar.How), ("title_en", x.En.Title), ("where_en", x.En.Place), ("how_en", x.En.How))))),
        ("full_guide", "waqti://guide"));
}
