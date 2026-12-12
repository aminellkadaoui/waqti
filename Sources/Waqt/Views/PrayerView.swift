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
    @State private var link = UserDefaults.standard.string(forKey: "yabiladiLink") ?? ""
    @State private var fetching = false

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
                else if prayers.months.isEmpty { emptyState } else { monthTable }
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
                    Text("\(city) · مواقيت وزارة الأوقاف").foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let next = prayers.next() {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(next.prayer.localizedName) بعد \(countdown(from: ctx.date, to: next.date))")
                            .font(.title3.weight(.semibold)).monospacedDigit()
                        Text(clockFormatter.string(from: next.date)).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            Menu("استيراد") {
                Button("من رابط yabiladi (المدينة المحفوظة)") { importLink() }.disabled(link.isEmpty)
                Button("من ملف CSV…") { importing = true }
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

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("مواقيت مدينتك كل شهر").font(.title2.weight(.semibold))
            step(1, "الأسهل: الصق رابط مدينتك من yabiladi", "ينقل مواقيت وزارة الأوقاف لمدينتك. افتح ar.yabiladi.com/prieres، واختر مدينتك، وانسخ الرابط. يحفظه التطبيق ويجلب مواقيت كل شهر بضغطة واحدة.") {
                HStack {
                    TextField("https://ar.yabiladi.com/prieres/details/…/city.html", text: $link)
                        .textFieldStyle(.roundedBorder).frame(maxWidth: 360)
                        .environment(\.layoutDirection, .leftToRight)
                    Button(fetching ? "جارٍ الجلب…" : "استيراد") { importLink() }.buttonStyle(.borderedProminent).disabled(link.isEmpty || fetching)
                }
            }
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
        .padding(24)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 14))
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

    private func importLink() {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespaces)), YabiladiImport.isSupported(url) else {
            message = String(localized: "يجب أن يكون الرابط صفحة مدينة من ar.yabiladi.com/prieres"); return
        }
        UserDefaults.standard.set(link, forKey: "yabiladiLink")
        fetching = true
        Task {
            do {
                let m = try await YabiladiImport.fetch(url)
                await MainActor.run { prayers.add(m); monthID = nil; message = String(localized: "تم: \(m.days.count) يومًا لمدينة \(m.city). راجعها ثم زامنها مع التقويم."); fetching = false }
            } catch {
                await MainActor.run { message = String(localized: "تعذّر جلب المواقيت: \(error.localizedDescription)"); fetching = false }
            }
        }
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
