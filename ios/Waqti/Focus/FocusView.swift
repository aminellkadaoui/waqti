import SwiftUI

/// «التركيز»: start a session (title + duration), see it count down, end it, review it.
/// History is the same sessions.json as the Mac's «جلسات التركيز».
struct FocusView: View {
    @Environment(FocusStore.self) private var focus

    var body: some View {
        @Bindable var focus = focus
        NavigationStack {
            List {
                Section {
                    if let r = focus.running { running(r) } else {
                        Button { focus.showStart = true } label: { Label("ابدأ جلسة", systemImage: "scope").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                            .listRowBackground(Color.clear)
                    }
                } footer: {
                    Text("في كل جلسة تحدد بنفسك ما يُعدّ عملًا وما يُعدّ تشتتًا، فيُقاس تركيزك على ما يجب أن تعمل عليه، لا على التطبيق المفتوح فقط.")
                }
                Section("جلسات التركيز") {
                    if focus.sessions.isEmpty {
                        Text("لا توجد جلسات بعد").foregroundStyle(.secondary)
                    }
                    ForEach(focus.sessions.reversed()) { s in
                        Button { if !s.isRunning { focus.reviewing = s } } label: { SessionRow(session: s) }
                            .buttonStyle(.plain)
                            .swipeActions { Button(role: .destructive) { focus.delete(s.id) } label: { Label("حذف", systemImage: "trash") } }
                    }
                }
            }
            .navigationTitle("التركيز")
            .toolbar { ToolbarItem(placement: .topBarLeading) { SettingsButton() } }
        }
    }

    private func running(_ r: FocusSession) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = r.remaining(at: ctx.date)
            let total = r.plannedEnd.timeIntervalSince(r.start)
            VStack(spacing: 12) {
                Text(r.title).font(Typo.heading(22)).multilineTextAlignment(.center)
                ZStack {
                    Circle().stroke(Color.accentColor.opacity(0.15), lineWidth: 12)
                    Circle().trim(from: 0, to: total > 0 ? 1 - left / total : 1)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(String(format: "%d:%02d", Int(left) / 60, Int(left) % 60))
                        .font(.system(size: 44, weight: .semibold, design: .rounded)).monospacedDigit()
                        .environment(\.layoutDirection, .leftToRight)
                }
                .frame(width: 200, height: 200)
                if r.isPaused {
                    Text("متوقفة للصلاة: \(r.title) · بقي \(durationText(r.remaining()))").font(.callout).foregroundStyle(.orange)
                    Button("استئناف") { focus.resume(r.id) }.buttonStyle(.borderedProminent)
                } else {
                    Text("جارية: \(r.title) · تنتهي \(clockFormatter.string(from: r.plannedEnd))").font(.callout).foregroundStyle(.green)
                }
                Button("إنهاء الجلسة", role: .destructive) { focus.finish(r.id) }.buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .onChange(of: left <= 0) { if left <= 0, !r.isPaused { focus.checkEnded() } }
        }
    }
}

struct SessionRow: View {
    let session: FocusSession
    var body: some View {
        let s = session
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(s.title).font(.body.weight(.medium))
                Text(relativeDay(s.start, time: true)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(durationText(s.end.timeIntervalSince(s.start))).monospacedDigit()
                Text(s.rating.map { String(repeating: "★", count: $0) } ?? "—").font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

/// Start sheet: «على ماذا ستعمل؟» + «المدة», as on the Mac (the phone cannot watch other apps,
/// so there is no work/distraction picker here).
struct StartSessionSheet: View {
    @Environment(FocusStore.self) private var focus
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var minutes = 50

    var body: some View {
        NavigationStack {
            Form {
                TextField("على ماذا ستعمل؟", text: $title, prompt: Text("مثال: مذاكرة الفصل الثالث"))
                Picker("المدة", selection: $minutes) {
                    ForEach([25, 50, 90, 120, 180], id: \.self) { Text("\($0) دقيقة").tag($0) }
                }
                Section {
                    Text("يصلك تنبيه عند انتهاء الجلسة، ثم تقيّمها.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("جلسة تركيز جديدة").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("ابدأ الجلسة") {
                        Notifier.requestAuthorization()
                        focus.start(title: title.trimmingCharacters(in: .whitespaces), minutes: minutes)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { title = focus.startTitle }
        }
    }
}

/// End-of-session review: rating, distraction, note (same fields as the Mac's review).
struct SessionReviewSheet: View {
    @Environment(FocusStore.self) private var focus
    @Environment(\.dismiss) private var dismiss
    @State var session: FocusSession

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("\(session.title) · \(clockFormatter.string(from: session.start))–\(clockFormatter.string(from: session.end))")
                        .foregroundStyle(.secondary)
                    LabeledContent("وقت العمل", value: durationText(session.end.timeIntervalSince(session.start)))
                }
                Section {
                    Picker("تقييمك للجلسة", selection: Binding(get: { session.rating ?? 0 }, set: { session.rating = $0 == 0 ? nil : $0 })) {
                        Text(verbatim: "—").tag(0)
                        ForEach(1...5, id: \.self) { Text(String(repeating: "★", count: $0)).tag($0) }
                    }
                    Picker("هل تشتّتّ؟", selection: Binding(get: { session.distraction ?? FocusSession.Distraction.none }, set: { session.distraction = $0 })) {
                        ForEach(FocusSession.Distraction.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    TextField("ملاحظة لنفسك", text: $session.note, prompt: Text("ما الذي ساعدك أو شتّتك؟"), axis: .vertical)
                        .lineLimit(2...6)
                }
            }
            .navigationTitle("كيف كانت الجلسة؟").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { focus.reviewing = nil; dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("حفظ") { focus.saveReview(session); dismiss() } }
            }
        }
    }
}
