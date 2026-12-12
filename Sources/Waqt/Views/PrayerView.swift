import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PrayerView: View {
    @Environment(PrayerStore.self) private var prayers
    @Environment(CalendarSync.self) private var calendar
    @State private var importing = false
    @State private var message: String?
    @State private var monthID: String?
    @State private var dropTargeted = false
    @State private var country = PrayerSourceSetup.initialCountry()
    @State private var showSetup = false

    @State private var tab = 0

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                header
                Picker("", selection: $tab) {
                    Text("المواقيت").tag(0)
                    Text("سجل الصلاة").tag(1)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                if tab == 1 { PrayerLogView() }
                else if prayers.months.isEmpty || PrayerSourceSetup.forcedCountry != nil { emptyState } else {
                    PrayerTodayOverview()
                    monthTable
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()
            CalendarPanel()
                .frame(width: 300)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importFiles(urls)
            case .failure(let e): message = e.localizedDescription
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { importFiles([url]) } }
                }
            }
            return true
        }
        .popup(isPresented: $showSetup) { PrayerSetupSheet() }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(8)
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("الصلاة").screenTitle()
                if let city = prayers.months.last?.city {
                    Text("\(city) · \((PrayerSource.current ?? .manual).label)").foregroundStyle(.secondary)
                }
            }
            Spacer()
            Menu("المصدر") {
                Button("تحديث الآن") {
                    PrayerAutoRefresh.run(prayers, force: true)
                    message = String(localized: "جارٍ تحديث المواقيت…")
                }
                .disabled(PrayerSource.current?.isAutomatic != true || prayers.refreshing)
                Button("تغيير البلد أو المدينة…") { showSetup = true }
                Button("استيراد يدوي (CSV)…") { importing = true }
            }
            .fixedSize()
        }
        .overlay(alignment: .bottomLeading) {
            if let message {
                Text(message).font(.callout).foregroundStyle(.secondary).offset(y: 22)
            }
        }
    }

    // MARK: Empty state: the monthly routine in three steps

    /// Scrolls: the guided file for countries without an official source is taller than a small window.
    private var emptyState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("مواقيت مدينتك كل شهر").font(.title2.weight(.semibold))
                PrayerSourceSetup(country: $country) { monthID = nil }
                if country == "MA" { moroccoManualSteps }
            }
            .padding(24)
            .frame(maxWidth: 620, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 14))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Morocco only: the Habous sheet by hand, when yabiladi is not available.
    @ViewBuilder private var moroccoManualSteps: some View {
            Text("أو بالطريقة اليدوية:").foregroundStyle(.secondary)
            step(2, "نزّل جدول مدينتك من موقع وزارة الأوقاف", "habous.gov.ma › مواقيت الصلاة › اختر مدينتك والشهر.") {
                Link("فتح موقع الوزارة", destination: URL(string: "https://www.habous.gov.ma")!)
            }
            step(3, "أعطه لـClaude مع هذا الطلب", "يحوّل الجدول إلى ملف CSV بالأوقات نفسها بالضبط، دون أي حساب.") {
                Button("نسخ الطلب") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(PrayerFile.assistantPrompt, forType: .string)
                    message = String(localized: "تم نسخ الطلب. الصقه في Claude مع صورة الجدول.")
                }
            }
            step(4, "استورد الملف هنا", "أو اسحبه وأفلته على هذه النافذة.") {
                Button("استيراد…") { importing = true }.buttonStyle(.borderedProminent)
            }
    }

    private func step<A: View>(_ n: Int, _ title: LocalizedStringKey, _ detail: LocalizedStringKey, @ViewBuilder action: () -> A) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(verbatim: "\(n)").font(.headline).frame(width: 28, height: 28).background(.tint.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary)
                action().padding(.top, 4)
            }
        }
    }

    // MARK: Month table

    private var selectedMonth: PrayerMonth? {
        prayers.months.first { $0.id == monthID } ?? currentMonth
    }

    private var currentMonth: PrayerMonth? {
        let today = PrayerDay(date: Calendar.current.dateComponents([.year, .month, .day], from: .now), times: [:]).id
        return prayers.months.first { $0.days.contains { $0.id == today } } ?? prayers.months.last
    }

    private var monthTable: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("الشهر", selection: Binding(get: { selectedMonth?.id }, set: { monthID = $0 })) {
                    ForEach(prayers.months) { Text($0.title).tag(Optional($0.id)) }
                }
                .labelsHidden()
                .frame(maxWidth: 260)
                Spacer()
                coverageNote
                if let m = selectedMonth {
                    Button(role: .destructive) { prayers.remove(m) } label: { Label("حذف الشهر", systemImage: "trash") }
                        .labelStyle(.iconOnly).help("حذف هذا الشهر من التطبيق")
                }
            }
            if let m = selectedMonth {
                let todayID = PrayerDay(date: Calendar.current.dateComponents([.year, .month, .day], from: .now), times: [:]).id
                Table(m.days) {
                    TableColumn("اليوم") { d in
                        Text(dayLabel(d)).fontWeight(d.id == todayID ? .bold : .regular)
                    }.width(min: 90, ideal: 110)
                    TableColumn(Prayer.fajr.localizedName) { cell($0, .fajr, todayID) }
                    TableColumn(Prayer.sunrise.localizedName) { cell($0, .sunrise, todayID).foregroundStyle(.secondary) }
                        .width(min: m.days.contains(where: { $0.times[.sunrise] != nil }) ? 60 : 0, ideal: m.days.contains(where: { $0.times[.sunrise] != nil }) ? 80 : 0, max: m.days.contains(where: { $0.times[.sunrise] != nil }) ? 120 : 0)
                    TableColumn(Prayer.dhuhr.localizedName) { cell($0, .dhuhr, todayID) }
                    TableColumn(Prayer.asr.localizedName) { cell($0, .asr, todayID) }
                    TableColumn(Prayer.maghrib.localizedName) { cell($0, .maghrib, todayID) }
                    TableColumn(Prayer.isha.localizedName) { cell($0, .isha, todayID) }
                }
            }
        }
    }

    private var coverageNote: some View {
        let left = prayers.daysCovered()
        return Group {
            if left <= 5 {
                Label(left == 0 ? "انتهت المواقيت: استورد الشهر القادم" : "بقي \(left) أيام: جهّز ملف الشهر القادم",
                      systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            } else {
                Text("المواقيت تكفي \(left) يومًا").foregroundStyle(.secondary)
            }
        }.font(.callout)
    }

    private func cell(_ d: PrayerDay, _ p: Prayer, _ todayID: String) -> some View {
        Text(d.time(p)?.text ?? "—").monospacedDigit().fontWeight(d.id == todayID ? .bold : .regular)
    }

    private func dayLabel(_ d: PrayerDay) -> String {
        guard let date = Calendar.current.date(from: d.date) else { return d.id }
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "EEEE d"
        return f.string(from: date)
    }

    private func importFiles(_ urls: [URL]) {
        var done: [String] = []
        for url in urls {
            do { done.append(try prayers.importFile(url).title) }
            catch { message = "\(url.lastPathComponent): \(error.localizedDescription)"; return }
        }
        monthID = nil
        message = String(localized: "تم استيراد \(done.joined(separator: String(localized: "، "))). راجع المواقيت، ثم زامنها مع التقويم.")
    }
}

// MARK: - Today: the next prayer with a live countdown, then today's list (like the landing-page demo)

struct PrayerTodayOverview: View {
    @Environment(PrayerStore.self) private var prayers
    @Environment(PrayerLogStore.self) private var log
    @Environment(ActivityTracker.self) private var tracker
    @State private var checks: [String: PrayerCheck] = [:]

    private var today: [PrayerStore.Occurrence] {
        prayers.occurrences(includeSunrise: true).filter { Calendar.current.isDateInToday($0.date) }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 12) {
                    nextCard(now: ctx.date)
                    ReminderCard()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                todayList(now: ctx.date).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(height: 360)
        .onAppear(perform: reload)
        .onChange(of: tracker.revision) { if tracker.revision % 30 == 0 { reload() } }
    }

    @ViewBuilder private func nextCard(now: Date) -> some View {
        if let n = prayers.next(after: now) {
            let prep = n.date.addingTimeInterval(TimeInterval(-BlockEngine.prepMinutes * 60))
            VStack(alignment: .leading, spacing: 6) {
                Text("الصلاة القادمة").font(.callout).foregroundStyle(.orange)
                Text("\(n.prayer.localizedName) · \(clockFormatter.string(from: n.date))").font(.title2.weight(.bold))
                Text(verbatim: countdownSeconds(from: now, to: n.date))
                    .font(.system(size: 34, weight: .medium)).monospacedDigit().padding(.top, 4)
                if BlockEngine.prepMinutes > 0 {
                    Text("الاستعداد يبدأ \(clockFormatter.string(from: prep))").font(.callout).foregroundStyle(.orange)
                    PrepStripes().frame(height: 8).padding(.top, 6)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        } else {
            Text("لا توجد مواقيت قادمة.").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func todayList(now: Date) -> some View {
        let next = prayers.next(after: now)
        return VStack(alignment: .leading, spacing: 3) {
            Text(relativeDay(Calendar.current.startOfDay(for: now), time: false))
                .font(.callout).foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(.quaternary.opacity(0.6), in: Capsule())
                .padding(.bottom, 4)
            ForEach(today) { o in row(o, isNext: o.id == next?.id, now: now) }
        }
    }

    private func row(_ o: PrayerStore.Occurrence, isNext: Bool, now: Date) -> some View {
        let sunrise = !o.prayer.isPrayer
        let c = checks[o.id]
        let shown = o.date <= now ? c?.shown : nil
        return HStack(spacing: 10) {
            Group {
                if sunrise { Color.clear }
                else if o.date <= now { statusMenu(o, c) }
                else { Image(systemName: "circle").foregroundStyle(.tertiary) }
            }
            .frame(width: 18)
            Text(o.prayer.localizedName).fontWeight(sunrise ? .regular : .medium)
            Text(clockFormatter.string(from: o.date)).monospacedDigit()
            Spacer()
            if isNext {
                Text("بعد \(countdownSeconds(from: now, to: o.date))").font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(.orange)
            } else if !sunrise, let shown {
                Text(Self.label(shown)).font(.callout).foregroundStyle(CalendarView.color(shown))
            }
        }
        .foregroundStyle(sunrise ? .secondary : .primary)
        .padding(.horizontal, 10).frame(height: 34)
        .background(isNext ? Color.orange.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
    }

    /// The status circle of a past prayer: click to say how it went (the tracker's guess until then).
    private func statusMenu(_ o: PrayerStore.Occurrence, _ c: PrayerCheck?) -> some View {
        let shown = c?.shown
        return Menu {
            Button { mark(o, .onTime) } label: { Label("صلّيتها في وقتها", systemImage: "checkmark.circle.fill") }
            Button { mark(o, .late) } label: { Label("صلّيتها متأخرًا", systemImage: "clock.badge.checkmark") }
            Button { mark(o, .missed) } label: { Label("لم أصلِّها", systemImage: "xmark.circle.fill") }
            if c?.manual != nil {
                Divider()
                Button("الرجوع إلى التسجيل التلقائي") { mark(o, nil) }
            }
        } label: {
            Image(nsImage: Self.statusImage(shown))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("كيف صلّيتها؟")
    }

    private func mark(_ o: PrayerStore.Occurrence, _ m: PrayerMark?) {
        log.set(o, mark: m)
        reload()
    }

    static func label(_ m: PrayerMark) -> LocalizedStringKey {
        switch m { case .onTime: "في وقتها"; case .late: "متأخّرة"; case .missed: "لم تُصلَّ" }
    }

    /// Coloured symbol as a non-template image (menu labels draw template images in one colour).
    static func statusImage(_ m: PrayerMark?) -> NSImage {
        let (name, color): (String, NSColor) = switch m {
        case .onTime: ("checkmark.circle.fill", .systemGreen)
        case .late: ("clock.fill", .systemOrange)
        case .missed: ("xmark.circle.fill", .systemRed)
        case nil: ("circle", .tertiaryLabelColor)
        }
        let colors: [NSColor] = m == nil ? [color] : [.white, color]   // white mark on a coloured disc
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular).applying(.init(paletteColors: colors))
        let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) ?? NSImage()
        img.isTemplate = false
        return img
    }

    private func reload() {
        let day = Calendar.current.startOfDay(for: .now)
        let evs = (try? tracker.db?.events(from: day.addingTimeInterval(-3600), to: .now)) ?? []
        var m: [String: PrayerCheck] = [:]
        for o in today where o.prayer.isPrayer { m[o.id] = log.check(o, events: evs) }
        checks = m
    }
}

/// Diagonal stripes for the get-ready slot before the adhan.
struct PrepStripes: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(.orange.opacity(0.15)))
            ctx.clip(to: Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4))
            var x: CGFloat = -size.height
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: 0))
                ctx.stroke(p, with: .color(.orange.opacity(0.5)), lineWidth: 3)
                x += 7
            }
        }
    }
}

// MARK: - Calendar panel (inspector on the trailing side)

struct CalendarPanel: View {
    @Environment(PrayerStore.self) private var prayers
    @Environment(CalendarSync.self) private var calendar
    @State private var result: String?
    @State private var prepTick = 0

    var body: some View {
        @Bindable var prayers = prayers
        Form {
            SwiftUI.Section("التقويم") {
                if calendar.authorized {
                    Picker("تُكتب في", selection: $prayers.settings.calendarID) {
                        Text("اختر…").tag(String?.none)
                        ForEach(calendar.calendars, id: \.calendarIdentifier) { c in
                            Text("\(c.title) · \(c.source.title)").tag(Optional(c.calendarIdentifier))
                        }
                    }
                    Toggle("مشغول (لا يمكن حجز هذا الوقت)", isOn: $prayers.settings.markBusy)
                } else {
                    Text("يحتاج وقتي إلى إذن التقويم لكتابة المواقيت.").foregroundStyle(.secondary)
                    Button("السماح بالوصول إلى التقويم") { Task { await calendar.requestAccess() } }
                }
            }
            SwiftUI.Section("شكل الحدث") {
                Stepper(value: Binding(get: { BlockEngine.prepMinutes }, set: { BlockEngine.prepMinutes = $0; prepTick += 1 }), in: 0...30) {
                    Text("الاستعداد قبل الأذان: \(BlockEngine.prepMinutes) دقائق").id(prepTick)
                }
                .help("يبدأ حدث الصلاة في التقويم قبل الأذان بهذه المدة، للوضوء والاستعداد، ويصلك تنبيه.")
                ForEach(Prayer.allCases) { p in
                    PrayerOptionRow(prayer: p)
                }
            }
            SwiftUI.Section {
                Button {
                    do {
                        let r = try calendar.syncPrayers(prayers)
                        result = String(localized: "أُضيف \(r.added)، وعُدّل \(r.updated)، وحُذف \(r.removed).")
                    } catch { result = error.localizedDescription }
                } label: {
                    Label("زامن مع التقويم", systemImage: "arrow.triangle.2.circlepath").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!calendar.authorized || prayers.settings.calendarID == nil || prayers.months.isEmpty)
                if let result { Text(result).font(.callout).foregroundStyle(.secondary) }
                if let s = calendar.status { Text(s).font(.callout).foregroundStyle(.orange) }
            } footer: {
                Text("يكتب المواقيت من اليوم حتى آخر يوم في الملفات، ولا يعدّل أو يحذف إلا الأحداث التي كتبها وقتي.")
            }
        }
        .formStyle(.grouped)
    }
}

struct PrayerOptionRow: View {
    @Environment(PrayerStore.self) private var prayers
    let prayer: Prayer

    var body: some View {
        let o = prayers.settings.options(for: prayer)
        VStack(alignment: .leading, spacing: 6) {
            Toggle(prayer.localizedName, isOn: bind(\.enabled))
            if o.enabled {
                HStack {
                    Stepper("\(o.durationMinutes) د", value: bind(\.durationMinutes), in: 5...90, step: 5)
                    Spacer()
                    Picker("تنبيه", selection: bind(\.alertMinutesBefore)) {
                        Text("بدون").tag(Int?.none)
                        ForEach([0, 5, 10, 15, 30], id: \.self) { m in
                            Text(m == 0 ? "في وقتها" : "قبل \(m) د").tag(Optional(m))
                        }
                    }
                    .labelsHidden().frame(width: 110)
                }
                .font(.callout)
            }
        }
    }

    private func bind<T>(_ kp: WritableKeyPath<PrayerEventOptions, T>) -> Binding<T> {
        Binding(
            get: { prayers.settings.options(for: prayer)[keyPath: kp] },
            set: { v in
                var o = prayers.settings.options(for: prayer)
                o[keyPath: kp] = v
                prayers.settings.options[prayer.rawValue] = o
            }
        )
    }
}
