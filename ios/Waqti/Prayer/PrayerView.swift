import SwiftUI
import UniformTypeIdentifiers

/// «الصلاة»: today's times with the next prayer's countdown, the month, «سجل الصلاة»,
/// import (yabiladi link or CSV) and the alerts. Same words as the Mac's PrayerView.
struct PrayerView: View {
    @Environment(PrayerStore.self) private var prayers
    @State private var tab = 0
    @State private var importing = false
    @State private var message: String?
    @State private var link = UserDefaults.standard.string(forKey: "yabiladiLink") ?? ""
    @State private var fetching = false
    @State private var prep = Notifier.prepMinutes
    @State private var alertsOn = Notifier.prayerAlertsOn

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    Picker("", selection: $tab) {
                        Text("المواقيت").tag(0)
                        Text("سجل الصلاة").tag(1)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
                    if tab == 1 { PrayerLogView() }
                    else if prayers.months.isEmpty { emptyState }
                    else { today; alerts; month; importCard }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu("استيراد") {
                        Button("من رابط yabiladi (المدينة المحفوظة)") { importLink() }.disabled(link.isEmpty)
                        Button("من ملف CSV…") { importing = true }
                    }
                }
                ToolbarItem(placement: .topBarLeading) { SettingsButton() }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText], allowsMultipleSelection: true) { r in
                switch r {
                case .success(let urls): importFiles(urls)
                case .failure(let e): message = e.localizedDescription
                }
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("الصلاة").screenTitle()
            if let city = prayers.months.last?.city {
                Text("\(city) · مواقيت وزارة الأوقاف").foregroundStyle(.secondary)
            }
            if let next = prayers.next() {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(next.prayer.localizedName) بعد \(countdown(from: ctx.date, to: next.date))")
                            .font(.title2.weight(.semibold)).monospacedDigit()
                        Spacer()
                        Text(clockFormatter.string(from: next.date)).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .padding(14)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    // MARK: Today

    private var todayID: String { PrayerDay(date: Calendar.current.dateComponents([.year, .month, .day], from: .now), times: [:]).id }

    private var currentMonth: PrayerMonth? {
        prayers.months.first { $0.days.contains { $0.id == todayID } } ?? prayers.months.last
    }

    @ViewBuilder private var today: some View {
        if let m = currentMonth, let d = m.days.first(where: { $0.id == todayID }) {
            let next = prayers.next()
            Card {
                Text("اليوم").font(.headline)
                ForEach(Prayer.allCases) { p in
                    if let t = d.time(p) {
                        let isNext = next.map { $0.prayer == p && Calendar.current.isDateInToday($0.date) } ?? false
                        HStack {
                            Text(p.localizedName).fontWeight(isNext ? .bold : .regular)
                            Spacer()
                            Text(t.text).monospacedDigit().fontWeight(isNext ? .bold : .regular)
                        }
                        .foregroundStyle(p.isPrayer ? (isNext ? Color.accentColor : .primary) : .secondary)
                    }
                }
            }
        } else {
            Label("انتهت المواقيت: استورد الشهر القادم", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
        }
    }

    // MARK: Alerts

    private var alerts: some View {
        Card {
            Toggle("تنبيه عند الأذان", isOn: $alertsOn)
                .onChange(of: alertsOn) { Notifier.prayerAlertsOn = alertsOn; reschedule() }
            Stepper(value: $prep, in: 0...30) {
                Text("الاستعداد قبل الأذان: \(prep) دقائق")
            }
            .onChange(of: prep) { Notifier.prepMinutes = prep; reschedule() }
            .disabled(!alertsOn)
            Text("يصلك تنبيه قبل الأذان بهذه المدة للوضوء والاستعداد، ثم تنبيه عند الأذان بالوقت.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Month

    private var month: some View {
        Card {
            if let m = currentMonth {
                HStack {
                    Text(m.title).font(.headline)
                    Spacer()
                    coverageNote
                }
                Grid(alignment: .center, horizontalSpacing: 6, verticalSpacing: 6) {
                    GridRow {
                        Text("اليوم").gridColumnAlignment(.leading)
                        ForEach(Prayer.allCases.filter(\.isPrayer)) { Text($0.localizedName) }
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(m.days) { d in
                        GridRow {
                            Text(dayLabel(d)).gridColumnAlignment(.leading)
                            ForEach(Prayer.allCases.filter(\.isPrayer)) { p in Text(d.time(p)?.text ?? "—").monospacedDigit() }
                        }
                        .font(.caption)
                        .fontWeight(d.id == todayID ? .bold : .regular)
                        .foregroundStyle(d.id == todayID ? Color.accentColor : .primary)
                    }
                }
                Button(role: .destructive) { prayers.remove(m); reschedule() } label: { Label("حذف الشهر", systemImage: "trash") }
                    .font(.callout)
            }
        }
    }

    private var coverageNote: some View {
        let left = prayers.daysCovered()
        return Group {
            if left <= 5 {
                Text(left == 0 ? "انتهت المواقيت: استورد الشهر القادم" : "بقي \(left) أيام: جهّز ملف الشهر القادم").foregroundStyle(.orange)
            } else {
                Text("المواقيت تكفي \(left) يومًا").foregroundStyle(.secondary)
            }
        }.font(.caption)
    }

    private func dayLabel(_ d: PrayerDay) -> String {
        guard let date = Calendar.current.date(from: d.date) else { return d.id }
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "EEE d"
        return f.string(from: date)
    }

    // MARK: Import

    private var linkField: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("https://ar.yabiladi.com/prieres/details/…/city.html", text: $link)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .environment(\.layoutDirection, .leftToRight)
            Button(fetching ? "جارٍ الجلب…" : "استيراد") { importLink() }
                .buttonStyle(.borderedProminent).disabled(link.isEmpty || fetching)
        }
    }

    private var importCard: some View {
        Card {
            Text("مواقيت مدينتك كل شهر").font(.headline)
            linkField
            Button("من ملف CSV…") { importing = true }
        }
    }

    private var emptyState: some View {
        Card {
            Text("مواقيت مدينتك كل شهر").font(.title3.weight(.semibold))
            step(1, "الأسهل: الصق رابط مدينتك من yabiladi", "ينقل مواقيت وزارة الأوقاف لمدينتك. افتح ar.yabiladi.com/prieres، واختر مدينتك، وانسخ الرابط. يحفظه التطبيق ويجلب مواقيت كل شهر بضغطة واحدة.") {
                linkField
            }
            Text("أو بالطريقة اليدوية:").foregroundStyle(.secondary)
            step(2, "أعطه لـClaude مع هذا الطلب", "يحوّل الجدول إلى ملف CSV بالأوقات نفسها بالضبط، دون أي حساب.") {
                Button("نسخ الطلب") {
                    UIPasteboard.general.string = PrayerFile.assistantPrompt
                    message = String(localized: "تم نسخ الطلب. الصقه في Claude مع صورة الجدول.")
                }
            }
            step(3, "استورد الملف هنا", "") {
                Button("استيراد…") { importing = true }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func step<A: View>(_ n: Int, _ title: LocalizedStringKey, _ detail: LocalizedStringKey, @ViewBuilder action: () -> A) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: "\(n)").font(.headline).frame(width: 28, height: 28).background(Color.accentColor.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).font(.callout)
                action().padding(.top, 4)
            }
        }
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
                await MainActor.run {
                    prayers.add(m); reschedule(); fetching = false
                    message = String(localized: "تم: \(m.days.count) يومًا لمدينة \(m.city).")
                }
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
        reschedule()
        message = String(localized: "تم استيراد \(done.joined(separator: String(localized: "، "))).")
    }

    private func reschedule() {
        Notifier.requestAuthorization { _ in Notifier.schedulePrayers(prayers) }
    }
}
