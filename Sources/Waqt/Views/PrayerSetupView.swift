import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Country first. A country with an official source the app can read (Morocco, Singapore, Malaysia)
/// is set up once and refreshed every month. Any other country gets the guided monthly file
/// (search the ministry table → AI → upload) and, off by default, a temporary approximate calculation.
/// Used in onboarding, in the prayer screen and in the «إضافة المواقيت» popup.
struct PrayerSourceSetup: View {
    @Environment(PrayerStore.self) private var prayers
    @Binding var country: String
    var onDone: (() -> Void)? = nil

    @State private var link: String
    @State private var city: String
    @State private var zone: String
    @State private var method: Int?
    @State private var approximate: Bool
    @State private var message: String?
    @State private var busy = false
    @State private var importing = false

    init(country: Binding<String>, onDone: (() -> Void)? = nil) {
        _country = country
        self.onDone = onDone
        let saved = PrayerSource.current
        var link = UserDefaults.standard.string(forKey: "yabiladiLink") ?? ""
        var city = UserDefaults.standard.string(forKey: PrayerOfficial.cityKey) ?? ""
        var zone = JAKIMZones.defaultZone, method: Int? = nil, approximate = false
        switch saved {
        case .yabiladi(let l): link = l
        case .jakim(let z): zone = z
        case .aladhan(let c, let cc, let m, _):
            city = c
            if m != PrayerMethods.official(for: cc) { method = m }
            approximate = !PrayerOfficial.isSupported(cc)
        default: break
        }
        _link = State(initialValue: link)
        _city = State(initialValue: city)
        _zone = State(initialValue: zone)
        _method = State(initialValue: method)
        _approximate = State(initialValue: approximate)
    }

    /// `--prayer-setup EG` (hidden launch argument, for screenshots) forces a country.
    static var forcedCountry: String? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--prayer-setup"), i + 1 < a.count else { return nil }
        return a[i + 1].uppercased()
    }

    /// The saved source's country, else the last country chosen, else the Mac's region.
    static func initialCountry() -> String {
        forcedCountry ?? PrayerSource.current?.countryCode
            ?? UserDefaults.standard.string(forKey: PrayerOfficial.countryKey) ?? PrayerCountries.regionDefault
    }

    private var methodBinding: Binding<Int> {
        Binding(get: { method ?? PrayerMethods.official(for: country) },
                set: { method = $0 == PrayerMethods.official(for: country) ? nil : $0 })
    }

    /// What will be used if the user presses the button now.
    private var plannedSource: PrayerSource {
        switch country {
        case "MA": .yabiladi(link: link.trimmingCharacters(in: .whitespaces))
        case "SG": .muis
        case "MY": .jakim(zone: zone)
        default: .aladhan(city: city.trimmingCharacters(in: .whitespaces), country: country,
                          method: methodBinding.wrappedValue, school: PrayerMethods.school(for: country))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("البلد") { CountryPicker(selection: $country) }
            if PrayerOfficial.isSupported(country) {
                officialSetup
            } else {
                OfficialFileWizard(country: country, city: $city) { approximate = false }
                Divider().padding(.vertical, 4)
                approximateSetup
            }
        }
        .onChange(of: country) {
            method = nil; message = nil
            if Self.forcedCountry == nil { UserDefaults.standard.set(country, forKey: PrayerOfficial.countryKey) }
        }
        .onChange(of: city) { UserDefaults.standard.set(city, forKey: PrayerOfficial.cityKey) }
        .onChange(of: approximate) {
            // Turning the calculation off stops its monthly refresh; the days already added stay.
            if !approximate, case .aladhan = PrayerSource.current { PrayerSource.current = .manual }
            message = nil
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            var done: [String] = []
            for url in urls {
                do { done.append(try prayers.importFile(url).title) }
                catch { message = "\(url.lastPathComponent): \(error.localizedDescription)"; return }
            }
            if PrayerSource.current == nil { PrayerSource.current = .manual }
            message = String(localized: "تم استيراد \(done.joined(separator: String(localized: "، "))). راجع المواقيت، ثم زامنها مع التقويم.")
            if prayers.covers() { onDone?() }
        }
    }

    // MARK: Countries with an official source

    @ViewBuilder private var officialSetup: some View {
        switch country {
        case "MA":
            Text("افتح ar.yabiladi.com/prieres، واختر مدينتك، ثم الصق الرابط هنا.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("https://ar.yabiladi.com/prieres/details/…/city.html", text: $link)
                    .textFieldStyle(.roundedBorder).environment(\.layoutDirection, .leftToRight)
                fetchButton.disabled(link.isEmpty || busy)
            }
        case "SG":
            HStack {
                Text("تُجلب مواقيت سنغافورة الرسمية كما هي.").foregroundStyle(.secondary)
                Spacer()
                fetchButton.disabled(busy)
            }
        default:
            Text("تُجلب مواقيت ماليزيا الرسمية من JAKIM كما هي. اختر منطقتك.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Picker("المنطقة", selection: $zone) {
                    ForEach(JAKIMZones.all, id: \.code) { z in Text(verbatim: "\(z.code) · \(z.places)").tag(z.code) }
                }
                .frame(maxWidth: 380)
                Spacer()
                fetchButton.disabled(busy)
            }
        }
        Text(plannedSource.label).font(.callout).foregroundStyle(.secondary)
        Text("تُحدَّث المواقيت تلقائيًا كل شهر، دون أي خطوة منك.").font(.callout).foregroundStyle(.secondary)
        if let message { Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        Button("استيراد يدوي (CSV)") { importing = true }.buttonStyle(.link)
    }

    // MARK: Temporary calculation (off by default)

    @ViewBuilder private var approximateSetup: some View {
        Toggle(isOn: $approximate) {
            VStack(alignment: .leading, spacing: 2) {
                Text("استخدم حسابًا تقريبيًا مؤقتًا (Aladhan)")
                Text("حساب فلكي وليس جدول الوزارة، وقد يختلف عنه ببضع دقائق. يتوقف عندما ترفع ملف الجدول الرسمي.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch)
        if approximate {
            LabeledContent("المدينة") {
                TextField("اسم المدينة", text: $city).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
            }
            LabeledContent("طريقة الحساب") {
                Picker("طريقة الحساب", selection: methodBinding) {
                    ForEach(PrayerMethods.all, id: \.self) { id in
                        if id == PrayerMethods.official(for: country) {
                            Text("\(PrayerMethods.name(id)) (المعتمدة في هذا البلد)").tag(id)
                        } else {
                            Text(PrayerMethods.name(id)).tag(id)
                        }
                    }
                }
                .labelsHidden().frame(maxWidth: 320)
            }
            HStack {
                Text(plannedSource.label).font(.callout).foregroundStyle(.secondary)
                Spacer()
                fetchButton.disabled(city.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var fetchButton: some View {
        Button(busy ? "جارٍ الجلب…" : "جلب المواقيت") { fetch() }.buttonStyle(.borderedProminent)
    }

    private func fetch() {
        let source = plannedSource
        if case .yabiladi(let l) = source, URL(string: l).map(YabiladiImport.isSupported) != true {
            message = String(localized: "يجب أن يكون الرابط صفحة مدينة من ar.yabiladi.com/prieres"); return
        }
        busy = true
        message = nil
        Task {
            do {
                let months = try await PrayerFetch.months(for: source)
                await MainActor.run {
                    months.forEach(prayers.add)
                    PrayerSource.current = source
                    UserDefaults.standard.set(Calendar.current.startOfDay(for: .now), forKey: PrayerAutoRefresh.lastFetchKey)
                    prayers.refreshFailed = false
                    let count = months.reduce(0) { $0 + $1.days.count }
                    message = String(localized: "تم: \(count) يومًا لمدينة \(months.first?.city ?? "").")
                    busy = false
                    onDone?()
                }
            } catch {
                await MainActor.run { message = String(localized: "تعذّر جلب المواقيت: \(error.localizedDescription)"); busy = false }
            }
        }
    }
}

// MARK: - Guided monthly file (countries without an official source)

/// Three steps with «ابدأ» / «التالي» / «رجوع»: search the ministry table, turn it into the app's CSV
/// with any AI, upload it. The app itself calls no AI and no search engine: it only opens links in the browser.
struct OfficialFileWizard: View {
    @Environment(PrayerStore.self) private var prayers
    let country: String
    @Binding var city: String
    var onImported: () -> Void = {}

    private enum Outcome { case ok(PrayerMonth), failed(String, file: String?) }

    @State private var step = OfficialFileWizard.forcedStep ?? 0
    @State private var copied = false
    @State private var choosing = false
    @State private var dropTargeted = false
    @State private var outcome: Outcome?

    /// `--prayer-step 1…3` (hidden launch argument, for screenshots).
    static var forcedStep: Int? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--prayer-step"), i + 1 < a.count, let n = Int(a[i + 1]) else { return nil }
        return min(max(n, 0), 3)
    }

    private var countryName: String { PrayerCountries.name(country) }
    private var query: String { PrayerWizard.searchQuery(city: city, countryName: countryName) }
    private var titles: [String] {
        [String(localized: "ابحث عن جدول بلدك"), String(localized: "حوّله إلى ملف بالذكاء الاصطناعي"), String(localized: "ارفع الملف")]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                Text("عذرًا، لم نجد بعدُ مصدرًا رسميًا دقيقًا لمواقيت الصلاة في بلدك يمكن ربطه تلقائيًا.")
                    .fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))

            if step == 0 { intro } else {
                stepper
                Group {
                    switch step {
                    case 1: searchStep
                    case 2: promptStep
                    default: uploadStep
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    Spacer()
                    Button("رجوع") { step -= 1 }
                    if step == 1 {
                        Button("انتهيت من البحث، التالي") { step = 2 }.buttonStyle(.borderedProminent)
                    } else if step == 2 {
                        Button("التالي") { step = 3 }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .onAppear { if Self.forcedStep == 3 { showDebugPreview() } }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            switch result {
            case .success(let url): importFile(url)
            case .failure(let e): outcome = .failed(e.localizedDescription, file: nil)
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("يمكنك أن تضيف جدول وزارة الأوقاف في بلدك بنفسك: ثلاث خطوات قصيرة، مرة في بداية كل شهر.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(titles.indices, id: \.self) { i in
                HStack(spacing: 10) {
                    Text(verbatim: "\(i + 1)").font(.callout.weight(.semibold))
                        .frame(width: 24, height: 24).background(Color.accentColor.opacity(0.18), in: Circle())
                    Text(titles[i])
                }
            }
            HStack {
                Spacer()
                Button("ابدأ") { step = 1 }.buttonStyle(.borderedProminent)
            }
        }
    }

    private var stepper: some View {
        HStack(spacing: 6) {
            ForEach(titles.indices, id: \.self) { i in
                Text(verbatim: "\(i + 1) · \(titles[i])").font(.callout.weight(i + 1 == step ? .semibold : .regular))
                    .lineLimit(1)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(i + 1 == step ? Color.accentColor.opacity(0.18) : .clear, in: Capsule())
                    .foregroundStyle(i + 1 <= step ? .primary : .secondary)
            }
        }
    }

    // MARK: Step 1

    private var searchStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("المدينة") {
                TextField("اسم المدينة", text: $city).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
            }
            HStack(spacing: 10) {
                Button { NSWorkspace.shared.open(PrayerWizard.searchURL(query: query)) } label: {
                    Label("ابحث في Google", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                Text(verbatim: query).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
            tip("اختر موقع وزارة الأوقاف أو الشؤون الدينية في بلدك، لا المواقع التي تحسب المواقيت.")
            tip("ابحث عن جدول الشهر كاملًا لمدينتك: صفحة أو ملف PDF.")
            tip("خذ صورة للجدول (⌘⇧4) أو انسخ رابطه، لتعطيه للذكاء الاصطناعي في الخطوة التالية.")
        }
    }

    // MARK: Step 2

    private var promptStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("افتح Claude أو ChatGPT، الصق البرومبت، وأرفق صورة الجدول أو رابطه، ثم احفظ الرد كملف .csv")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(PrayerWizard.aiPrompt(city: city, countryName: countryName), forType: .string)
                    copied = true
                } label: {
                    Label(copied ? "تم نسخ البرومبت" : "نسخ البرومبت", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
                Button("فتح Claude") { NSWorkspace.shared.open(PrayerWizard.claudeURL) }
                Button("فتح ChatGPT") { NSWorkspace.shared.open(PrayerWizard.chatGPTURL) }
            }
            DisclosureGroup("عرض البرومبت") {
                ScrollView {
                    Text(verbatim: PrayerWizard.aiPrompt(city: city, countryName: countryName))
                        .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 130)
            }
            tip("لحفظ الرد: استعمل زر التنزيل فوق الملف في Claude أو ChatGPT، أو انسخ الرد والصقه مباشرة في الخطوة التالية.")
        }
    }

    // MARK: Step 3

    private var uploadStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 8) {
                Image(systemName: "arrow.down.doc").font(.system(size: 22)).foregroundStyle(.secondary)
                Text("اسحب ملف .csv وأفلته هنا").foregroundStyle(.secondary)
                HStack {
                    Button("اختر الملف…") { choosing = true }.buttonStyle(.borderedProminent)
                    Button("لصق الرد من الحافظة") { importPasted() }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 110)
            .background(dropTargeted ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.5),
                                                                       style: StrokeStyle(lineWidth: 1.5, dash: [6])))
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                guard let p = providers.first else { return false }
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { importFile(url) } }
                }
                return true
            }
            switch outcome {
            case .ok(let month): preview(month)
            case .failed(let why, let file):
                VStack(alignment: .leading, spacing: 4) {
                    Label("لم يُقبل الملف", systemImage: "xmark.octagon.fill").foregroundStyle(.red).fontWeight(.semibold)
                    // The file name on its own line, so a Latin name doesn't flip the Arabic sentence.
                    if let file { Text(verbatim: file).font(.callout.monospaced()).foregroundStyle(.secondary) }
                    Text(verbatim: why).fixedSize(horizontal: false, vertical: true)
                    Text("انسخ هذه الرسالة إلى الذكاء الاصطناعي واطلب منه تصحيح الملف، ثم ارفعه مرة أخرى.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            case nil: EmptyView()
            }
        }
    }

    private func preview(_ month: PrayerMonth) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("تم: \(month.days.count) يومًا · \(month.title)", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green).fontWeight(.semibold)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    Text("التاريخ")
                    ForEach(PrayerFile.columns) { Text($0.localizedName) }
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(month.days.prefix(4)) { day in
                    GridRow {
                        Text(verbatim: day.id)
                        ForEach(PrayerFile.columns) { p in Text(verbatim: day.time(p)?.text ?? "–") }
                    }
                    .font(.callout.monospacedDigit())
                }
            }
            .padding(10)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            Text("المواقيت مفعّلة الآن. كرّر هذه الخطوات في بداية كل شهر لجدول الشهر الجديد؛ وسيظهر شريط أحمر عندما تقترب المواقيت من نهايتها.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tip(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: "•").foregroundStyle(.secondary)
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Import

    private func importFile(_ url: URL) {
        do { accept(try prayers.importFile(url)) }
        catch { outcome = .failed(error.localizedDescription, file: url.lastPathComponent) }
    }

    private func importPasted() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        do {
            let month = try PrayerFile.parse(text)
            prayers.add(month)
            accept(month)
        } catch { outcome = .failed(error.localizedDescription, file: nil) }
    }

    /// The official file wins: a temporary calculation stops so it does not overwrite these days.
    private func accept(_ month: PrayerMonth) {
        PrayerSource.current = .manual
        UserDefaults.standard.set(country, forKey: PrayerOfficial.countryKey)
        prayers.refreshFailed = false
        outcome = .ok(month)
        onImported()
    }

    /// `--prayer-preview file.csv` with `--prayer-step 3` (screenshots): shows the result of a file without importing it.
    private func showDebugPreview() {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--prayer-preview"), i + 1 < a.count else { return }
        let url = URL(fileURLWithPath: a[i + 1])
        do { outcome = .ok(try PrayerFile.parse(String(contentsOf: url, encoding: .utf8))) }
        catch { outcome = .failed(error.localizedDescription, file: url.lastPathComponent) }
    }
}

/// A button showing the country; opens a searchable list.
struct CountryPicker: View {
    @Binding var selection: String
    @State private var open = false
    @State private var query = ""

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 6) {
                Text(PrayerCountries.name(selection))
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
        }
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(spacing: 8) {
                TextField("ابحث عن بلد", text: $query).textFieldStyle(.roundedBorder)
                List(PrayerCountries.sorted().filter { PrayerCountries.matches($0, query) }, id: \.self) { code in
                    Button {
                        selection = code; open = false; query = ""
                    } label: {
                        HStack {
                            Text(PrayerCountries.name(code))
                            Spacer()
                            if code == selection { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
            }
            .padding(10)
            .frame(width: 300, height: 360)
            .environment(\.layoutDirection, AppLanguage.direction)
        }
    }
}

/// The setup in its own popup (from the red banner, the launch popup or «تغيير المصدر…»).
struct PrayerSetupSheet: View {
    @Environment(\.closePopup) private var closePopup
    @State private var country = PrayerSourceSetup.initialCountry()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("مواقيت الصلاة لمدينتك").font(Typo.heading(22))
                Spacer()
                CloseCircle { closePopup?() }
            }
            PrayerSourceSetup(country: $country) { closePopup?() }
        }
        .padding(24)
        .frame(width: 620)
    }
}

private struct CloseCircle: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(Color.red, in: Circle())
        }
        .buttonStyle(.plain).help(String(localized: "إغلاق"))
        .keyboardShortcut(.cancelAction)
    }
}

// MARK: - Loud warning when there are no prayer times

/// Red, not closable, pinned at the top of the main window content.
struct PrayerAlertBanner: View {
    @Environment(PrayerStore.self) private var prayers
    let onAdd: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 600)) { ctx in
            if let alert = prayers.alert(now: ctx.date) {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    if alert == .missing {
                        Text("لم تُضف مواقيت الصلاة بعد — وقتي مبني عليها. أضفها الآن").fontWeight(.semibold)
                    } else {
                        Text("المواقيت تنتهي قريبًا — ولم ينجح التحديث التلقائي. أضف مواقيت الشهر القادم.").fontWeight(.semibold)
                    }
                    Spacer()
                    Button("إضافة المواقيت", action: onAdd).buttonStyle(.borderedProminent).tint(.red)
                }
                .font(.callout)
                .padding(10)
                .background(Color.red.opacity(0.2))
            }
        }
    }
}

/// Shown at every launch while there are no times for today. After ✕ the red banner stays.
struct PrayerMissingPopup: View {
    @Environment(\.closePopup) private var closePopup
    let onAdd: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack { Spacer(); CloseCircle { closePopup?() } }
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 36)).foregroundStyle(.red)
            Text("لم تُضف مواقيت الصلاة بعد — وقتي مبني عليها. أضفها الآن")
                .font(Typo.heading(20)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button("إضافة المواقيت") { closePopup?(); onAdd() }
                .buttonStyle(.borderedProminent).tint(.red).controlSize(.large).keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(width: 420)
    }
}
