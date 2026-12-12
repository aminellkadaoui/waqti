import Foundation

/// The app map («دليل وقتي»): every screen, feature and setting — where it is, what it does, how to use it —
/// in Arabic and English. Served as the MCP resource `waqti://guide`, answered by the tool `app_guide`,
/// and put in the in-app assistant's system prompt so it can answer «كيف أسوي…».
/// Keep it in step with the UI (same names as the buttons and screens).
struct GuideEntry {
    struct Text { var title: String; var place: String; var what: String; var how: String }
    var id: String
    var keywords: String
    var ar: Text
    var en: Text
}

enum AppGuide {
    static let entries: [GuideEntry] = [
        e("sidebar", "شريط جانبي اقسام sidebar sections navigation",
          ar: ("أقسام وقتي", "الشريط الجانبي للنافذة الرئيسية", "المهام، المساعد، ثم «التتبع» (النشاطات، جلسات التركيز، الإحصائيات، التقارير)، ثم «التحكم» (الحظر، التقويم، الصلاة)، ثم المشاريع من تقاويمك، والإعدادات. في الأسفل: الصلاة القادمة ووقت الاستعداد.", "اضغط أي قسم لفتحه. اضغط مشروعًا لترى نشاطات ذلك المشروع فقط."),
          en: ("Waqti's sections", "Main window sidebar", "Tasks, Assistant, then «Tracking» (Activities, Focus sessions, Stats, Reports), «Control» (Blocks, Calendar, Prayer), projects from your calendars, and Settings. At the bottom: the next prayer and the get-ready time.", "Click a section to open it. Click a project to see only its activities.")),
        e("tasks", "مهام مهمة task todo notion قاعدة بيانات board لوحة جدول",
          ar: ("المهام", "الشريط الجانبي › المهام", "قاعدة مهام مثل Notion: الحالة (Not started، In progress، مؤجل، Done)، الموعد، المشروع، وصفحة لكل مهمة فيها نص وقائمة تحقق ومهام فرعية. عروض محفوظة: قائمة أو جدول أو لوحة.", "«جديد» لمهمة جديدة (أو من قالب). افتح المهمة لتكتب تفاصيلها. «تصفية» و«ترتيب» في الأعلى، ويمكن حفظ العرض. اسحب مهمة فوق أخرى أو استخدم «إضافة مهمة فرعية»."),
          en: ("Tasks", "Sidebar › Tasks", "A Notion-like task database: status (Not started, In progress, Postponed, Done), due date, project, and a page per task with text, a checklist and sub-tasks. Saved views: list, table or board.", "«New» adds a task (or from a template). Open a task to write its details. «Filter» and «Sort» at the top; views can be saved. Drag a task onto another or use «Add sub-task».")),
        e("tasks_import", "notion csv استيراد import",
          ar: ("استيراد مهام Notion", "المهام › قائمة «جديد» › «استيراد من Notion (CSV)…»", "ينقل قاعدة مهام Notion إلى وقتي (العنوان، الحالة، الموعد، المشروع).", "في Notion: ⋯ › Export › Markdown & CSV، ثم اختر ملف CSV في وقتي."),
          en: ("Import Notion tasks", "Tasks › «New» menu › «Import from Notion (CSV)…»", "Brings a Notion task database into Waqti (title, status, due date, project).", "In Notion: ⋯ › Export › Markdown & CSV, then pick the CSV file in Waqti.")),
        e("activities", "نشاطات نشاط تتبع تايملاين timeline activity tracking مشتت تشتت عمل",
          ar: ("النشاطات", "الشريط الجانبي › التتبع › النشاطات", "خط زمني ليومك: كل تطبيق وموقع ونافذة استخدمتها ومتى، والوقت بعيدًا عن الجهاز، وأحداث تقويمك فوقه.", "حدّد فترة بالسحب على الخط الزمني ثم «كل هذه الفترة تشتت» أو اجعلها عملًا، فتُصحّح التقارير. التتبع يحتاج إذن تسهيلات الاستخدام لعناوين النوافذ، وإذن الأتمتة لروابط المتصفح."),
          en: ("Activities", "Sidebar › Tracking › Activities", "A timeline of your day: every app, site and window you used and when, time away from the Mac, and your calendar events above it.", "Drag over the timeline to select a period, then mark it as distraction or work so the reports are corrected. Window titles need the Accessibility permission; browser addresses need Automation.")),
        e("away", "غياب بعيد عودة away came back ماذا فعلت",
          ar: ("ماذا فعلت أثناء غيابك؟", "يظهر تلقائيًا عند عودتك إلى الجهاز؛ الإعدادات › التتبع", "نافذة صغيرة تسألك ماذا فعلت (صلاة، أكل، رياضة…)، فيُحسب وقتك بعيدًا عن الجهاز. صلاة في وقتها تُسجَّل في سجل الصلاة.", "اختر نشاطًا أو أكثر واكتب ملاحظة إن أردت. لإيقافه: الإعدادات › التتبع › «اسألني عمّا فعلته عند عودتي»."),
          en: ("What did you do while away?", "Opens by itself when you come back; Settings › Tracking", "A small window asks what you did (prayer, food, sport…), so time away is counted. A prayer on time is logged in the prayer log.", "Pick one or more activities and add a note if you like. To stop it: Settings › Tracking › «Ask me what I did when I come back».")),
        e("sessions", "جلسة جلسات تركيز focus session pomodoro بومودورو ابدأ",
          ar: ("جلسات التركيز", "الشريط الجانبي › جلسات التركيز، أو شريط القائمة › «ابدأ جلسة تركيز…»، أو من أي مهمة", "تكتب ما ستعمل عليه والمدة وما يُعتبر عملًا (تطبيقات ومواقع وكلمات)، ويحظر وقتي المشتتات حسب «قائمة الحظر» التي تختارها. في النهاية تقرير: نسبة التركيز، ما شتّتك، وتقييمك.", "«ابدأ جلسة» › اكتب «ماذا ستنجز؟» › اختر المدة (أو «حتى ساعة معينة») › اختر قائمة الحظر › «ابدأ الجلسة». تتوقف الجلسة تلقائيًا للصلاة ثم تكمل بـ«استئناف». «إنهاء الجلسة» يفتح المراجعة."),
          en: ("Focus sessions", "Sidebar › Focus sessions, menu bar › «Start a focus session…», or from any task", "You write what you'll work on, how long, and what counts as work (apps, sites, words); Waqti blocks distractions from the block list you pick. At the end: focus %, what distracted you, and your rating.", "«Start a session» › «What will you get done?» › duration (or «until a time») › block list › «Start». The session pauses for prayer and continues with «Resume». «End session» opens the review.")),
        e("event_work", "حدث تقويم جلسة تلقائية event work",
          ar: ("جلسة تلقائية لحدث في التقويم", "التقويم › اضغط حدثًا › «احجب المشتتات أثناء هذا الحدث»", "تربط تعريف العمل بحدث (أو كل الأحداث بنفس الاسم)، فتبدأ جلسة تركيز وحدها عندما يبدأ الحدث.", "افتح الحدث، حدّد تطبيقات ومواقع العمل، واختر «هذا الحدث فقط» أو «كل الأحداث بنفس الاسم»."),
          en: ("Automatic session for a calendar event", "Calendar › click an event › «Block distractions during this event»", "Attaches a work definition to an event (or every event with that name), so a focus session starts by itself when it begins.", "Open the event, choose the work apps and sites, and pick «This event only» or «All events with the same name».")),
        e("stats", "احصائيات إحصائيات stats تطبيقات ساعات",
          ar: ("الإحصائيات", "الشريط الجانبي › التتبع › الإحصائيات", "الوقت لكل تطبيق، الوقت في كل يوم مقسّمًا حسب التطبيق، أكثر ساعات اليوم نشاطًا، وأطول جلسة متواصلة.", "اختر الفترة من الأعلى (اليوم، الأسبوع، الشهر أو من/إلى)."),
          en: ("Stats", "Sidebar › Tracking › Stats", "Time per app, time per day split by app, your busiest hours, and the longest continuous stretch.", "Pick the period at the top (day, week, month or from/to).")),
        e("reports", "تقارير تقرير report focus تركيز نسبة اسبوع week عافية wellbeing",
          ar: ("التقارير", "الشريط الجانبي › التتبع › التقارير", "تقرير الفترة: وقت الجهاز، نسبة التركيز في الجلسات، المشتتات، المهام المنجزة، الصلوات في وقتها، الاتجاهات («هل تتطور؟»)، وبطاقة «العافية» (الحركة وأطول جلوس والسهر).", "اختر يومًا أو أسبوعًا أو شهرًا، أو «تقرير مخصص…». «تصدير…» يحفظه ملفًا."),
          en: ("Reports", "Sidebar › Tracking › Reports", "The period report: device time, focus % in sessions, distractions, tasks done, prayers on time, trends («Are you improving?»), and the «Wellbeing» card (movement, longest sitting, late nights).", "Pick a day, week or month, or «Custom report…». «Export…» saves it as a file.")),
        e("blocks", "حظر حجب block blocking مواقع تطبيقات قائمة cold turkey",
          ar: ("الحظر", "الشريط الجانبي › التحكم › الحظر", "قوائم حظر مثل Cold Turkey: لكل قائمة مواقع وصفحات واستثناءات وتطبيقات وكلمات، وجدول، واستراحة، وقفل. بطاقة لكل قائمة بمفتاح تشغيل وحالتها الآن.", "«حظر جديد» › تبويبات المحرر: المواقع، التطبيقات، الجدول، الاستراحة، القفل › «حفظ». شغّلها بالمفتاح الكبير على البطاقة. «قوائم جاهزة» تضيف التواصل الاجتماعي أو الفيديو أو الأخبار…"),
          en: ("Blocks", "Sidebar › Control › Blocks", "Cold Turkey-like block lists: each has sites, pages, exceptions, apps and words, a schedule, a break and a lock. One card per list with a big switch and its live status.", "«New block» › editor tabs: Sites, Apps, Schedule, Break, Lock › «Save». Turn it on with the card's big switch. «Ready lists» adds social media, video, news…")),
        e("block_sites", "مواقع صفحة استثناء reels shorts instagram youtube كلمات محظورة",
          ar: ("المواقع والصفحات والاستثناءات", "محرر الحظر › تبويب المواقع", "تحظر موقعًا كاملًا (instagram.com) أو صفحة منه (instagram.com/reels)، وتسمح بصفحات داخل موقع محظور (استثناءات). «احظر الإنترنت كله إلا…» يحظر كل شيء إلا الاستثناءات. الكلمات المحظورة تحظر أي صفحة أو نافذة فيها الكلمة.", "اكتب العنوان في «محظور» أو «مسموح». «قواعد Instagram وYouTube…» تختار Reels وShorts والاقتراحات بنقرة. حظر الصفحات والاستثناءات يحتاج إضافة المتصفح."),
          en: ("Sites, pages and exceptions", "Block editor › Sites tab", "Block a whole site (instagram.com) or one part (instagram.com/reels), and allow pages inside a blocked site (exceptions). «Block the whole internet except…» blocks everything but the exceptions. Blocked words block any page or window containing them.", "Type the address under Blocked or Allowed. «Instagram and YouTube rules…» picks Reels, Shorts and recommendations in one click. Page rules and exceptions need the browser extension.")),
        e("block_schedule", "جدول اوقات أسبوعي schedule weekly calendar تقويم",
          ar: ("جدول الحظر", "محرر الحظر › تبويب الجدول", "دائم، أو جدول أسبوعي (شبكة 7 أيام × 24 ساعة بخطوات نصف ساعة)، أو «من التقويم» أثناء أحداث تقاويم تختارها.", "اسحب على الشبكة لتلوين الأوقات. «نسخ الأحد إلى كل الأيام» يسرّع العمل."),
          en: ("Block schedule", "Block editor › Schedule tab", "Always, a weekly grid (7 days × 24 h in half-hour steps), or «From calendar» during events of calendars you choose.", "Drag over the grid to paint times. «Copy Sunday to every day» saves time.")),
        e("block_break", "استراحة بومودورو break pomodoro allowance مسموح",
          ar: ("الاستراحة", "محرر الحظر › تبويب الاستراحة", "بدون، أو بومودورو (عمل ثم استراحة يتوقف فيها الحظر)، أو دقائق مسموحة في اليوم. وإيقاف مؤقت عند كل أذان إن أردت.", "اختر النوع والدقائق."),
          en: ("Breaks", "Block editor › Break tab", "None, Pomodoro (work then a break where the block pauses), or allowed minutes per day. Optionally a pause at each adhan.", "Pick the kind and the minutes.")),
        e("block_lock", "قفل lock مقفل timer نص عشوائي restart إعادة تشغيل delay مهلة",
          ar: ("أقفال الحظر", "محرر الحظر › تبويب القفل", "بدون قفل؛ مؤقت (حتى وقت تختاره)؛ نص عشوائي تكتبه بيدك؛ نطاق ساعات يُسمح فيه التعديل؛ مهلة بعد طلب الفتح؛ حتى إعادة التشغيل. القائمة المقفلة تقبل الإضافة فقط، ولا يمكن إيقافها أو تخفيفها، ولا إنهاء وقتي أثناءها.", "اختر القفل ثم «حفظ». لفتح نص عشوائي: «اكتب النص لفتح القفل». للمهلة: «اطلب فتح القفل»."),
          en: ("Block locks", "Block editor › Lock tab", "No lock; timer (until a time); random text typed by hand; a range of hours when edits are allowed; a delay after asking to unlock; until restart. A locked list only accepts additions: it can't be switched off or loosened, and Waqti can't be quit meanwhile.", "Pick the lock and «Save». Random text: «Type the text to unlock». Delay: «Request unlock».")),
        e("block_ai", "ذكاء اصطناعي ملف json قائمة prompt تصدير استيراد",
          ar: ("قائمة حظر بمساعدة الذكاء الاصطناعي", "الحظر › «أنشئ قائمة بمساعدة الذكاء الاصطناعي»، و«تصدير ملف…» على البطاقة", "ينسخ طلبًا جاهزًا تعطيه لأي ذكاء اصطناعي فيصنع ملف قائمة ‎.json تستورده. ويمكن تصدير أي قائمة ملفًا.", "انسخ الطلب، الصق النتيجة في ملف، ثم استورده. أو اطلب من «المساعد» داخل وقتي أن ينشئها مباشرة."),
          en: ("Block list with AI", "Blocks › «Create a list with AI», and «Export file…» on a card", "Copies a ready prompt for any AI that produces a .json list file to import. Any list can be exported as a file.", "Copy the prompt, save the answer as a file, import it. Or ask Waqti's «Assistant» to create it directly.")),
        e("blocking_service", "خدمة الحظر service hosts كلمة السر password",
          ar: ("خدمة حظر المواقع", "الحظر › «تثبيت خدمة الحظر»", "خدمة صغيرة في النظام تحظر المواقع في كل المتصفحات (ملف hosts)، وتعيد فتح وقتي إن أُغلق بالقوة أثناء قفل.", "اضغط «تثبيت خدمة الحظر» وأدخل كلمة سر الماك مرة واحدة. «تحديث الخدمة» يظهر عند وجود نسخة أحدث."),
          en: ("Website-blocking service", "Blocks › «Install the blocking service»", "A small system service that blocks sites in every browser (hosts file) and reopens Waqti if it is force-quit during a lock.", "Click «Install the blocking service» and enter your Mac password once. «Update the service» shows when a newer version exists.")),
        e("extension", "إضافة المتصفح extension brave chrome edge",
          ar: ("إضافة المتصفح", "الحظر › إضافة المتصفح › «طريقة التثبيت»", "إضافة لـ Brave وChrome وEdge تحظر صفحات محددة (Reels، Shorts)، وتسمح بالاستثناءات، وتخفي الاقتراحات. تتكلم مع وقتي على جهازك فقط.", "افتح صفحة الإضافات › فعّل وضع المطوّر › «تحميل غير مُعبّأ» › اختر مجلد الإضافة الذي يفتحه وقتي."),
          en: ("Browser extension", "Blocks › Browser extension › «How to install»", "An extension for Brave, Chrome and Edge that blocks specific pages (Reels, Shorts), allows exceptions and hides recommendations. It only talks to Waqti on your Mac.", "Open the extensions page › Developer mode › «Load unpacked» › pick the folder Waqti opens.")),
        e("freeze", "تجميد freeze شاشة",
          ar: ("تجميد الجهاز", "الحظر › تجميد الجهاز", "يغطي الشاشة بعدّ تنازلي فلا تستخدم الجهاز إلا التطبيقات المسموحة. يدوي («جمّد الجهاز … دقيقة»)، أو بجدول، أو بعد كل أذان.", "اختر المدة واضغط «جمّد»، أو فعّل الجدول. أضف التطبيقات المسموحة."),
          en: ("Freeze the Mac", "Blocks › Freeze", "Covers the screen with a countdown so only the allowed apps can be used. Manual («Freeze for … minutes»), scheduled, or after each adhan.", "Pick the length and «Freeze», or turn on the schedule. Add allowed apps.")),
        e("quick_block", "حظر سريع quick focus menubar شريط القائمة",
          ar: ("الحظر السريع وشريط القائمة", "أيقونة وقتي في شريط القائمة أعلى الشاشة", "الصلاة القادمة، الجلسة الجارية (+10 د، إنهاء ومراجعة)، «حظر سريع» لمدة تختارها مع قفل مؤقت، ووقت الجهاز اليوم.", "اضغط أيقونة وقتي في شريط القائمة."),
          en: ("Quick block and menu bar", "Waqti's icon in the menu bar", "The next prayer, the running session (+10 min, End and review), «Quick block» for a chosen time with a timer lock, and today's device time.", "Click Waqti's icon in the menu bar.")),
        e("calendar", "تقويم calendar أحداث google outlook",
          ar: ("التقويم", "الشريط الجانبي › التحكم › التقويم", "تقويمك الحقيقي (تقاويم الماك وGoogle وOutlook) مع نشاطك على الجهاز فوق كل حدث، وأوقات الحظر ومواقيت الصلاة.", "اسمح بالوصول إلى التقويم. «حدث جديد» يضيف حدثًا. «إضافة حساب Google أو Outlook…» يفتح Internet Accounts."),
          en: ("Calendar", "Sidebar › Control › Calendar", "Your real calendar (Mac, Google, Outlook calendars) with your activity over each event, block times and prayer times.", "Allow calendar access. «New event» adds one. «Add a Google or Outlook account…» opens Internet Accounts.")),
        e("prayer", "صلاة مواقيت prayer adhan أذان استعداد",
          ar: ("الصلاة", "الشريط الجانبي › التحكم › الصلاة", "مواقيت مدينتك الرسمية كل شهر، الصلاة القادمة، وقت الاستعداد قبل الأذان، كتابة الصلوات في تقويمك، وسجل الصلاة.", "أول مرة: «إعداد المواقيت». المغرب وسنغافورة وماليزيا تلقائيًا؛ غيرها بملف الشهر الرسمي (دليل من 3 خطوات). «زامن مع التقويم» يكتب الصلوات في التقويم الذي تختاره."),
          en: ("Prayer", "Sidebar › Control › Prayer", "Your city's official monthly times, the next prayer, get-ready time before the adhan, prayers written into your calendar, and the prayer log.", "First time: «Set up times». Morocco, Singapore and Malaysia are automatic; elsewhere upload the official monthly file (3-step guide). «Sync with calendar» writes prayers to the calendar you pick.")),
        e("prayer_log", "سجل الصلاة صليت متأخر لم أصل prayer log",
          ar: ("سجل الصلاة", "الصلاة › سجل الصلاة", "يقدّر وقتي هل قمت عن الجهاز بعد الأذان، وتصحّح أنت: «صلّيتها في وقتها»، «صلّيتها متأخرًا»، «لم أصلِّها».", "اضغط الصلاة في السجل واختر."),
          en: ("Prayer log", "Prayer › Prayer log", "Waqti estimates whether you left the Mac after the adhan; you correct it: on time, late, or missed.", "Click a prayer in the log and choose.")),
        e("prayer_first", "الصلاة أولا توقف الجلسة pause prayer",
          ar: ("الصلاة أولًا", "تلقائي في الجلسات والحظر السريع", "عند وقت الاستعداد تتوقف الجلسة أو الحظر السريع ويُحفظ الوقت المتبقي، ثم «استئناف» بعد الصلاة.", "لا شيء تفعله؛ مدة الاستعداد في الإعدادات (الاستعداد قبل الأذان)."),
          en: ("Prayer first", "Automatic in sessions and quick block", "At the get-ready time the session or quick block pauses and keeps the time left; «Resume» after the prayer.", "Nothing to do; the get-ready length is a setting.")),
        e("settings", "اعدادات إعدادات settings لغة language أذونات permissions",
          ar: ("الإعدادات", "الشريط الجانبي › الإعدادات", "اللغة (العربية، English، Français، Español)، المساعد الذكي، الأذونات (التقويم، تسهيلات الاستخدام، الأتمتة، الإشعارات)، التتبع، الأصوات، يومك والتقارير، المزامنة مع الآيفون، iCloud Drive، التحديثات، خطوات الإعداد.", "افتح الإعدادات واختر القسم."),
          en: ("Settings", "Sidebar › Settings", "Language (Arabic, English, French, Spanish), AI assistant, permissions (Calendars, Accessibility, Automation, Notifications), tracking, sounds, your day and reports, iPhone sync, iCloud Drive, updates, setup steps.", "Open Settings and pick the section.")),
        e("day_reports", "يومي تقرير يومي أسبوعي نوم حركة bedtime move reminder",
          ar: ("يومك والتقارير", "الإعدادات › يومك والتقارير", "متى يبدأ يومك وينتهي، تقرير يومي وأسبوعي كإشعار، موعد نومك (السهر)، هدف الحركة وتذكير بعد جلوس طويل.", "غيّر الأوقات والمفاتيح."),
          en: ("Your day and reports", "Settings › Your day and reports", "When your day starts and ends, daily and weekly report notifications, bedtime (late nights), a move goal and a reminder after sitting long.", "Change the times and switches.")),
        e("iphone", "آيفون ايفون iphone مزامنة sync wifi icloud tailscale",
          ar: ("المزامنة مع الآيفون", "الإعدادات › المزامنة مع الآيفون", "تطبيق الآيفون يتصل بالماك عبر Wi-Fi (بدون إنترنت ولا حساب) أو عبر مجلد iCloud Drive. المهام والجلسات في الاتجاهين.", "«ربط آيفون» › في الآيفون «من الماك» › «اربط عبر Wi-Fi» › امسح الرمز أو اكتب الرقم."),
          en: ("iPhone sync", "Settings › iPhone sync", "The iPhone app connects to the Mac over Wi-Fi (no internet, no account) or through an iCloud Drive folder. Tasks and sessions sync both ways.", "«Pair an iPhone» › on the iPhone «From the Mac» › «Pair over Wi-Fi» › scan the code or type the number.")),
        e("updates", "تحديث updates جديد",
          ar: ("التحديثات", "الإعدادات › التحديثات", "يفحص وقتي التحديثات من GitHub ويثبتها بضغطة «تحديث الآن». «ما الجديد» يعرض التغييرات.", "فعّل الفحص التلقائي أو اضغط «ما الجديد»."),
          en: ("Updates", "Settings › Updates", "Waqti checks GitHub for updates and installs them with «Update now». «What's new» lists the changes.", "Turn on automatic checks or click «What's new».")),
        e("assistant", "مساعد ذكاء اصطناعي assistant ai claude chatgpt gemini ollama مفتاح key",
          ar: ("المساعد", "الشريط الجانبي › المساعد؛ الإعدادات › المساعد الذكي", "محادثة داخل وقتي تنفّذ طلباتك: مهام، جلسات، قوائم حظر، صلاة، تقارير. تختار المزوّد: Claude أو ChatGPT أو Gemini بمفتاحك، أو نموذج محلي عبر Ollama. يسألك قبل أي قفل أو حذف.", "الإعدادات › المساعد الذكي › اختر المزوّد والصق مفتاحك (يُحفظ في ملف على جهازك فقط). ثم اكتب في «المساعد» أو اضغط سؤالًا جاهزًا."),
          en: ("Assistant", "Sidebar › Assistant; Settings › AI assistant", "A chat inside Waqti that does what you ask: tasks, sessions, block lists, prayer, reports. Pick the provider: Claude, ChatGPT or Gemini with your own key, or a local model through Ollama. It asks before any lock or removal.", "Settings › AI assistant › pick the provider and paste your key (kept in a file on your Mac only). Then type in «Assistant» or click a ready question.")),
        e("mcp", "mcp claude desktop claude code ربط connect",
          ar: ("التحكم بوقتي من Claude", "الإعدادات › المساعد الذكي › «اربط بـ Claude Desktop» أو «اربط بـ Claude Code»", "خادم MCP محلي داخل وقتي، فيتحكم Claude في وقتي من الشات: مهام، جلسات، حظر، تقارير. يعمل على جهازك فقط.", "اضغط «اربط بـ Claude Desktop» ثم أعد تشغيل Claude Desktop. أو انسخ أمر Claude Code والصقه في الطرفية."),
          en: ("Control Waqti from Claude", "Settings › AI assistant › «Connect to Claude Desktop» or «Connect to Claude Code»", "A local MCP server in Waqti so Claude controls it from chat: tasks, sessions, blocks, reports. Runs on your Mac only.", "Click «Connect to Claude Desktop» then restart Claude Desktop. Or copy the Claude Code command into Terminal.")),
        e("privacy", "خصوصية privacy بيانات data",
          ar: ("الخصوصية والبيانات", "الإعدادات › الخصوصية", "كل البيانات على جهازك في ‎~/Library/Application Support/Waqt. لا خادم ولا حساب. المساعد يرسل محادثتك فقط إلى المزوّد الذي تختاره أنت، أو لا شيء مع Ollama.", "احذف المجلد أو انسخه احتياطيًا متى شئت."),
          en: ("Privacy and data", "Settings › Privacy", "All data stays on your Mac in ~/Library/Application Support/Waqt. No server, no account. The assistant sends your chat only to the provider you choose, or nothing with Ollama.", "Back up or delete the folder whenever you like.")),
    ]

    private static func e(_ id: String, _ keywords: String, ar: (String, String, String, String), en: (String, String, String, String)) -> GuideEntry {
        GuideEntry(id: id, keywords: keywords, ar: .init(title: ar.0, place: ar.1, what: ar.2, how: ar.3), en: .init(title: en.0, place: en.1, what: en.2, how: en.3))
    }

    /// The whole guide as Markdown (MCP resource and the assistant's system prompt).
    static func markdown() -> String {
        var out = "# دليل وقتي · Waqti guide\n"
        for x in entries {
            out += "\n## \(x.ar.title) · \(x.en.title)\n"
            out += "- المكان: \(x.ar.place)\n- ما هو: \(x.ar.what)\n- الطريقة: \(x.ar.how)\n"
            out += "- Where: \(x.en.place)\n- What: \(x.en.what)\n- How: \(x.en.how)\n"
        }
        return out
    }

    /// Short version for the system prompt (Arabic only, fewer tokens).
    static func compact() -> String {
        entries.map { "• \($0.ar.title) — \($0.ar.place): \($0.ar.what) الطريقة: \($0.ar.how)" }.joined(separator: "\n")
    }

    /// Best entries for a question («كيف أحظر الريلز؟»).
    static func search(_ question: String, limit: Int = 3) -> [GuideEntry] {
        let words = Set(tokens(question).filter { $0.count >= 2 && !stop.contains($0) })
        guard !words.isEmpty else { return Array(entries.prefix(limit)) }
        let scored = entries.map { x -> (GuideEntry, Int) in
            let strong = Set(tokens(x.ar.title + " " + x.en.title + " " + x.keywords))
            let weak = Set(tokens([x.ar.place, x.ar.what, x.ar.how, x.en.place, x.en.what, x.en.how].joined(separator: " ")))
            var s = 0
            for w in words {
                if strong.contains(w) { s += 3 } else if strong.contains(where: { $0.hasPrefix(w) || w.hasPrefix($0) && $0.count >= 3 }) { s += 2 }
                if weak.contains(w) { s += 1 }
            }
            return (x, s)
        }
        let hits = scored.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
        return hits.isEmpty ? Array(entries.prefix(limit)) : Array(hits)
    }

    static func answer(_ question: String) -> JSONValue {
        let hits = search(question)
        return ["question": .string(question),
                "matches": .array(hits.map { x in
                    ["id": .string(x.id), "title": .string(x.ar.title), "where": .string(x.ar.place), "what": .string(x.ar.what), "how": .string(x.ar.how),
                     "title_en": .string(x.en.title), "where_en": .string(x.en.place), "how_en": .string(x.en.how)]
                }),
                "full_guide": "waqti://guide"]
    }

    static let stop: Set<String> = ["كيف", "اسوي", "اعمل", "ماذا", "هل", "في", "من", "على", "الى", "عن", "ما", "او", "لي", "how", "do", "the", "to", "a", "i", "in", "of", "what", "is", "can", "my"]

    /// Lower-case words with Arabic letters unified (أإآ→ا، ة→ه، ى→ي) and «ال» removed.
    static func tokens(_ s: String) -> [String] {
        var t = s.lowercased()
        for (a, b) in [("أ", "ا"), ("إ", "ا"), ("آ", "ا"), ("ة", "ه"), ("ى", "ي"), ("ـ", "")] { t = t.replacingOccurrences(of: a, with: b) }
        t = String(t.unicodeScalars.filter { !(0x064B...0x0652).contains($0.value) }.map(Character.init))
        return t.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.map { w in
            var w = w
            if w.hasPrefix("وال"), w.count > 4 { w.removeFirst(3) } else if w.hasPrefix("ال"), w.count > 3 { w.removeFirst(2) }
            return w
        }
    }
}
