import AppKit
import SwiftUI

/// Start a focus session: what is work in THIS session, project keywords, duration.
struct StartSessionSheet: View {
    @Environment(FocusStore.self) private var focus
    @Environment(ActivityTracker.self) private var tracker
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.closePopup) private var closePopup
    private func dismiss() { if let c = closePopup { c() } else { systemDismiss() } }
    @State private var title = ""
    @State private var minutes = 50
    @State private var durationMode = 0
    @State private var endAt = Date().addingTimeInterval(3600)
    @State private var pickedApps: [BlockedApp] = []
    @State private var pickedSites: [String] = []
    @State private var pickedExcluded: [String] = []
    @State private var keywords = ""
    @State private var blockDistractions = true
    @State private var recentApps: [ActivityRow] = []
    @State private var recentSites: [ActivityRow] = []
    @State private var extraSite = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("جلسة تركيز جديدة").font(Typo.heading(22))
            Form {
                TextField("على ماذا ستعمل؟", text: $title, prompt: Text("مثال: سكربت فيديو للعميل"))
                Picker("المدة", selection: $durationMode) {
                    Text("مدة محددة").tag(0)
                    Text("حتى ساعة معينة").tag(1)
                }
                .pickerStyle(.segmented)
                if durationMode == 0 {
                    HStack {
                        ForEach([25, 50, 90], id: \.self) { m in
                            Button("\(m) د") { minutes = m }.buttonStyle(.bordered).tint(minutes == m ? .accentColor : .secondary)
                        }
                        Spacer()
                        TextField("", value: $minutes, format: .number).frame(width: 56).multilineTextAlignment(.center)
                        Stepper("", value: $minutes, in: 5...600, step: 5).labelsHidden()
                        Text("دقيقة")
                    }
                } else {
                    DatePicker("تنتهي الجلسة عند", selection: $endAt, in: Date()..., displayedComponents: [.hourAndMinute])
                }
                Section {
                    TextField("كلمات المشروع", text: $keywords, prompt: Text("مثال: اسم المشروع، VSL"))
                    Text("اكتب كلمات تظهر في اسم الملف أو المجلد أو عنوان الصفحة. هكذا يُحسب وقتك في Premiere على هذا المشروع فقط، لا على أي مشروع آخر.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: { Text("ما المشروع؟") }
                Section {
                    WorkPicker(apps: $pickedApps, sites: $pickedSites, excluded: $pickedExcluded, keywords: $keywords)
                } header: { Text("ما الذي يُعدّ عملًا في هذه الجلسة؟") } footer: {
                    Text("كل شيء آخر يُحسب تشتتًا. مثلًا: إن كنت تكتب سكربتًا وتحتاج Instagram للبحث، اختره هنا.").font(.caption)
                }
                Toggle("احجب المشتتات طوال الجلسة (من قوائم الحظر، ما عدا ما اخترته كعمل)", isOn: $blockDistractions)
            }
            .formStyle(.grouped)
            HStack {
                Button("إلغاء") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("ابدأ الجلسة") { start() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 600, height: 640)
        .onAppear(perform: load)
    }

    private func chips(_ rows: [ActivityRow], selection: Binding<Set<String>>, isSite: Bool) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(rows) { r in
                let key = isSite ? r.title : (r.bundleID ?? r.id)
                let on = selection.wrappedValue.contains(key)
                Button {
                    if on { selection.wrappedValue.remove(key) } else { selection.wrappedValue.insert(key) }
                } label: {
                    HStack(spacing: 5) {
                        if isSite { SiteIcon(domain: r.title, size: 14) } else { AppIcon(bundleID: key, size: 14) }
                        Text(r.title).lineLimit(1)
                        if on { Image(systemName: "checkmark").font(.caption.bold()) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(on ? Color.green.opacity(0.22) : Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func load() {
        title = focus.startTitle
        let since = Calendar.current.date(byAdding: .day, value: -7, to: .now)!
        let evs = (try? tracker.db?.events(from: since, to: .now)) ?? []
        recentApps = Array(ActivitySummary.applications(evs).prefix(14))
        recentSites = Array(ActivitySummary.websites(evs).prefix(14))
        // Last session's choices as a starting point.
        if let last = focus.sessions.last {
            pickedApps = last.workApps; pickedSites = last.workSites
            keywords = last.keywords.joined(separator: String(localized: "، "))
        }
    }

    private func addSite() {
        if let s = normalizeSite(extraSite) {
            if !pickedSites.contains(s) { pickedSites.append(s) }
            if !recentSites.contains(where: { $0.title == s }) { recentSites.insert(ActivityRow(id: "w|" + s, title: s, duration: 0, kind: .site), at: 0) }
        }
        extraSite = ""
    }

    private func start() {
        let apps = pickedApps
        let kw = keywords.split(whereSeparator: { "،,".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let s = FocusSession(title: title, taskID: focus.startTaskID, start: Date(), plannedEnd: durationMode == 1 ? max(endAt, Date().addingTimeInterval(300)) : Date().addingTimeInterval(TimeInterval(max(5, minutes) * 60)),
                             workApps: apps, workSites: pickedSites, keywords: kw, excludedSites: pickedExcluded, blockDistractions: blockDistractions)
        focus.start(s)
        focus.startTitle = ""; focus.startTaskID = nil
        dismiss()
    }
}

/// End-of-session review: the numbers, what took the time, and the person's own rating.
struct SessionReviewSheet: View {
    @Environment(FocusStore.self) private var focus
    @Environment(ActivityTracker.self) private var tracker
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.closePopup) private var closePopup
    private func dismiss() { if let c = closePopup { c() } else { systemDismiss() } }
    @State var session: FocusSession
    @State private var report = SessionReport()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("كيف كانت الجلسة؟").font(Typo.heading(22))
            Text("\(session.title) · \(clockFormatter.string(from: session.start))–\(clockFormatter.string(from: session.end))").foregroundStyle(.secondary)
            HStack(spacing: 12) {
                stat("التركيز", "\(report.focusPercent)%", report.focusPercent >= 70 ? .green : .orange)
                stat("وقت العمل", durationText(report.onTask), .primary)
                stat("التشتت", durationText(report.offTask), .red)
                stat("أطول تركيز متواصل", durationText(report.longestStreak), .primary)
            }
            GroupBox("أين ذهب الوقت") {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(report.items.prefix(12)) { it in
                            HStack(spacing: 8) {
                                Text(durationText(it.duration)).monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
                                if let d = it.domain { SiteIcon(domain: d, size: 15) } else if let b = it.bundleID { AppIcon(bundleID: b, size: 15) }
                                Text(it.title).lineLimit(1)
                                Text(it.onTask ? "عمل" : "تشتت").font(.caption.weight(.semibold))
                                    .padding(.horizontal, 7).padding(.vertical, 1)
                                    .background((it.onTask ? Color.green : Color.red).opacity(0.2), in: Capsule())
                                Spacer()
                                if !it.onTask {
                                    Button("كان عملًا") { focus.markAsWork(session.id, item: it); refresh() }.controlSize(.small)
                                        .help("أضفه إلى ما يُعدّ عملًا في هذه الجلسة وأعد الحساب")
                                }
                            }
                        }
                    }
                }
                .frame(height: 180)
            }
            Form {
                Picker("تقييمك للجلسة", selection: Binding(get: { session.rating ?? 0 }, set: { session.rating = $0 == 0 ? nil : $0 })) {
                    Text("—").tag(0)
                    ForEach(1...5, id: \.self) { Text(String(repeating: "★", count: $0)).tag($0) }
                }
                Picker("هل تشتّتّ؟", selection: Binding(get: { session.distraction ?? .none }, set: { session.distraction = $0 })) {
                    ForEach(FocusSession.Distraction.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                TextField("ملاحظة لنفسك", text: $session.note, prompt: Text("ما الذي ساعدك أو شتّتك؟"), axis: .vertical)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("حفظ") { focus.saveReview(session); dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620)
        .onAppear(perform: refresh)
    }

    private func refresh() {
        if let s = focus.sessions.first(where: { $0.id == session.id }) {
            session.workApps = s.workApps; session.workSites = s.workSites
        }
        let evs = (try? tracker.db?.events(from: session.start, to: session.end)) ?? []
        report = FocusRules.report(session, events: evs)
    }

    private func stat(_ label: LocalizedStringKey, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).foregroundStyle(color).monospacedDigit()
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// «الجلسات»: history of focus sessions with their focus % and the person's own rating.
struct SessionsView: View {
    @Environment(FocusStore.self) private var focus
    @Environment(ActivityTracker.self) private var tracker
    @Environment(PlanSlipStore.self) private var planSlips

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("جلسات التركيز").screenTitle()
                Spacer()
                if let r = focus.running {
                    Text("جارية: \(r.title) · تنتهي \(clockFormatter.string(from: r.plannedEnd))").foregroundStyle(.green)
                    Button("إنهاء الجلسة") { focus.finish(r.id) }
                } else {
                    Button { focus.showStart = true } label: { Label("ابدأ جلسة", systemImage: "scope") }.buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
            Text("في كل جلسة تحدد بنفسك ما يُعدّ عملًا وما يُعدّ تشتتًا، فيُقاس تركيزك على ما يجب أن تعمل عليه، لا على التطبيق المفتوح فقط.")
                .foregroundStyle(.secondary).padding(.horizontal, 20).padding(.bottom, 10)
            if !planSlips.slips.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(planSlips.slips.suffix(10).reversed()) { p in
                            HStack(alignment: .firstTextBaseline) {
                                Image(systemName: "arrow.uturn.forward.circle").foregroundStyle(.orange)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("«\(p.title)» · \(relativeDay(p.originalStart, time: true)) ← \(relativeDay(p.newStart, time: true))").fontWeight(.medium)
                                    Text(p.instead.isEmpty ? String(localized: "لم يُسجَّل نشاط على الجهاز في الوقت الأصلي.")
                                                           : String(localized: "بدلًا منه: \(p.instead.joined(separator: "، "))"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let off = p.offTask { Text("تشتت \(durationText(off))").font(.caption).foregroundStyle(.red) }
                                Text("على الجهاز \(durationText(p.deviceTime))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Label("ما فات من خططك: \(planSlips.slips.count) تأجيل", systemImage: "calendar.badge.exclamationmark").font(.headline)
                }
                .padding(.horizontal, 20).padding(.bottom, 10)
            }
            Divider()
            if focus.sessions.isEmpty {
                ContentUnavailableView("لا توجد جلسات بعد", systemImage: "scope", description: Text("ابدأ جلسة من هنا، أو من شريط القائمة، أو من أي مهمة."))
            } else {
                Table(focus.sessions.reversed()) {
                    TableColumn("الجلسة") { s in Text(s.title) }.width(min: 160, ideal: 240)
                    TableColumn("اليوم") { s in Text(relativeDay(s.start, time: true)) }.width(min: 100, ideal: 130)
                    TableColumn("المدة") { s in Text(durationText(s.end.timeIntervalSince(s.start))).monospacedDigit() }.width(70)
                    TableColumn("التركيز") { s in
                        let p = FocusRules.report(s, events: (try? tracker.db?.events(from: s.start, to: s.end)) ?? []).focusPercent
                        Text("\(p)%").monospacedDigit().foregroundStyle(p >= 70 ? .green : .orange)
                    }.width(70)
                    TableColumn("تقييمك") { s in Text(s.rating.map { String(repeating: "★", count: $0) } ?? "—") }.width(80)
                    TableColumn("") { s in
                        Button("مراجعة") { focus.reviewing = s }.controlSize(.small)
                    }.width(80)
                }
            }
        }
    }
}

/// Wrapping row of chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 500
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > w, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
        return CGSize(width: w, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}
