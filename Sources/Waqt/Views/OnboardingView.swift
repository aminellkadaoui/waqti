import SwiftUI

/// First run: five short steps, each with one clear action. Can be skipped and reopened from Settings.
struct OnboardingView: View {
    @Environment(ActivityTracker.self) private var tracker
    @Environment(CalendarSync.self) private var calendar
    @Environment(PrayerStore.self) private var prayers
    @Environment(BlockerService.self) private var service
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.closePopup) private var closePopup
    private func dismiss() { if let c = closePopup { c() } else { systemDismiss() } }
    @State private var step = 0
    @State private var link = UserDefaults.standard.string(forKey: "yabiladiLink") ?? ""
    @State private var prayerMessage: String?

    private let titles = [String(localized: "مرحبًا"), String(localized: "الأذونات"), String(localized: "التقويم"), String(localized: "الصلاة"), String(localized: "الحظر")]

    var body: some View {
        @Bindable var tracker = tracker
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 6) {
                Button { finish() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22).background(Color.red, in: Circle())
                }
                .buttonStyle(.plain).help(String(localized: "إغلاق"))
                .keyboardShortcut(.cancelAction)
                Spacer().frame(width: 6)
                ForEach(titles.indices, id: \.self) { i in
                    Text("\(i + 1) · \(titles[i])").font(.callout.weight(i == step ? .semibold : .regular))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(i == step ? Color.accentColor.opacity(0.18) : .clear, in: Capsule())
                        .foregroundStyle(i <= step ? .primary : .secondary)
                }
            }
            Divider()
            Group {
                switch step {
                case 0:
                    page("مرحبًا بك في وقتي", "تطبيق واحد لوقتك: مهامك، وتقويمك، وأين يذهب وقتك، وحظر المشتتات، ومواقيت الصلاة. تبقى كل بياناتك على جهازك، بدون حساب وبدون خادم.") {
                        VStack(alignment: .leading, spacing: 8) {
                            LanguagePicker().frame(maxWidth: 320).padding(.bottom, 6)
                            Label("المهام: قائمتك على طريقة Notion", systemImage: "checklist")
                            Label("التقويم: تقويمك نفسه، متزامن", systemImage: "calendar")
                            Label("النشاطات: أين يذهب وقتك بالضبط", systemImage: "calendar.day.timeline.right")
                            Label("الحظر: المواقع والتطبيقات التي تشتّتك", systemImage: "hand.raised")
                            Label("الصلاة: مواقيت وزارة الأوقاف لمدينتك", systemImage: "sun.horizon")
                        }
                    }
                case 1:
                    page("الأذونات", "امنح وقتي هذه الأذونات ليعمل بشكل صحيح. تظهر علامة صح بجانب كل إذن مكتمل.") {
                        PermissionsView()
                    }
                case 2:
                    page("اربط تقويمك", "يستخدم وقتي تقويم الماك، لذلك يظهر أي حساب مربوط به (Google، iCloud، Outlook) في «التقويم» ويتزامن في الاتجاهين. ويستخدم Notion Calendar حساب Google، فيتزامن معه أيضًا.") {
                        VStack(alignment: .leading, spacing: 12) {
                            if calendar.authorized { Label("التقويم مربوط", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                            else { Button("السماح بالوصول إلى التقويم") { Task { await calendar.requestAccess() } }.buttonStyle(.borderedProminent) }
                            Button("إضافة حساب Google أو Outlook إلى الماك…") { ConnectCalendarView.openInternetAccounts() }
                            Text("في الإعدادات التي ستُفتح: اختر Google، وسجّل الدخول، ثم فعّل «التقويمات».").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                case 3:
                    page("مواقيت الصلاة لمدينتك", "مواقيت وزارة الأوقاف كما هي، بدون حساب. افتح ar.yabiladi.com/prieres، واختر مدينتك، ثم الصق الرابط هنا. وفي كل شهر يكفي أن تضغط «استيراد».") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                TextField("https://ar.yabiladi.com/prieres/details/…/city.html", text: $link)
                                    .textFieldStyle(.roundedBorder).environment(\.layoutDirection, .leftToRight)
                                Button("استيراد") { importPrayers() }.buttonStyle(.borderedProminent).disabled(link.isEmpty)
                            }
                            if let next = prayers.next() {
                                Label("القادمة: \(next.prayer.localizedName) \(clockFormatter.string(from: next.date)) · \(next.city)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                            }
                            if let m = prayerMessage { Text(m).font(.callout).foregroundStyle(.secondary) }
                        }
                    }
                default:
                    page("الحظر", "تُغلق التطبيقات المحظورة دون أي إعداد. أما المواقع فتحتاج إلى «خدمة الحظر»، ويطلب تثبيتها كلمة سر الماك مرة واحدة. يمكنك تأجيلها وتثبيتها لاحقًا من شاشة «الحظر».") {
                        HStack {
                            if service.installed { Label("خدمة الحظر مثبتة", systemImage: "checkmark.shield.fill").foregroundStyle(.green) }
                            else { Button("تثبيت خدمة الحظر") { service.install() } }
                            if let m = service.message { Text(m).font(.callout).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 260, alignment: .topLeading)
            Divider()
            HStack {
                Spacer()
                if step > 0 { Button("رجوع") { step -= 1 } }
                Button(step == titles.count - 1 ? "ابدأ" : "التالي") { if step == titles.count - 1 { finish() } else { step += 1 } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 620)
    }

    private func page<C: View>(_ title: LocalizedStringKey, _ text: LocalizedStringKey, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Typo.heading(24))
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            content().padding(.top, 6)
        }
    }

    private func importPrayers() {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespaces)), YabiladiImport.isSupported(url) else {
            prayerMessage = String(localized: "يجب أن يكون الرابط صفحة مدينة من ar.yabiladi.com/prieres"); return
        }
        UserDefaults.standard.set(link, forKey: "yabiladiLink")
        Task {
            do {
                let m = try await YabiladiImport.fetch(url)
                await MainActor.run { prayers.add(m); prayerMessage = String(localized: "تم: \(m.days.count) يومًا لمدينة \(m.city).") }
            } catch { await MainActor.run { prayerMessage = error.localizedDescription } }
        }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: "onboarded")
        dismiss()
    }
}
