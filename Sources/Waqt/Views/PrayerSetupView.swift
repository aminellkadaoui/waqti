import SwiftUI
import UniformTypeIdentifiers

/// Country + city (or the yabiladi link for Morocco): the times then come automatically every month.
/// Used in onboarding, in the prayer screen and in the «إضافة المواقيت» popup.
struct PrayerSourceSetup: View {
    @Environment(PrayerStore.self) private var prayers
    @Binding var country: String
    var onDone: (() -> Void)? = nil

    @State private var link: String
    @State private var city: String
    @State private var method: Int?
    @State private var message: String?
    @State private var busy = false
    @State private var importing = false

    init(country: Binding<String>, onDone: (() -> Void)? = nil) {
        _country = country
        self.onDone = onDone
        let saved = PrayerSource.current
        var link = UserDefaults.standard.string(forKey: "yabiladiLink") ?? "", city = "", method: Int? = nil
        switch saved {
        case .yabiladi(let l): link = l
        case .aladhan(let c, let cc, let m, _):
            city = c
            if m != PrayerMethods.official(for: cc) { method = m }
        default: break
        }
        _link = State(initialValue: link)
        _city = State(initialValue: city)
        _method = State(initialValue: method)
    }

    /// The saved source's country, else the Mac's region.
    static func initialCountry() -> String {
        PrayerSource.current?.countryCode ?? PrayerCountries.regionDefault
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
        default: .aladhan(city: city.trimmingCharacters(in: .whitespaces), country: country,
                          method: methodBinding.wrappedValue, school: PrayerMethods.school(for: country))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("البلد") { CountryPicker(selection: $country) }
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
                    Spacer()
                    fetchButton.disabled(city.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                }
            }
            Text(plannedSource.label).font(.callout).foregroundStyle(.secondary)
            Text("تُحدَّث المواقيت تلقائيًا كل شهر، دون أي خطوة منك.").font(.callout).foregroundStyle(.secondary)
            if let message { Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            Button("استيراد يدوي (CSV)") { importing = true }.buttonStyle(.link)
        }
        .onChange(of: country) { method = nil; message = nil }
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
        .frame(width: 560)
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
