import AppKit
import SwiftUI

/// Menu items to label a stretch of time by hand: distraction, work, remove, note.
/// Used in right-click menus (timeline selection, the activity list, calendar events, session review).
struct LabelMenuItems: View {
    let spans: [LabelSpan]
    /// Names for the targets (bundle ID or domain → what the person sees), for the «… only» submenus.
    var names: [String: String] = [:]
    /// Calendar events: the label covers everything used in that time.
    var wholeTime = false

    var body: some View {
        let labels = ActivityLabels.shared
        if wholeTime {
            Button("كل ما استُخدم في هذا الوقت تشتت") { labels.set(.distraction, spans: spans) }
            Button("كل ما استُخدم في هذا الوقت عمل") { labels.set(.work, spans: spans) }
        } else {
            Button("تشتت في هذه الفترة") { labels.set(.distraction, spans: spans) }
            Button("عمل في هذه الفترة") { labels.set(.work, spans: spans) }
        }
        Button("إزالة التصنيف") { labels.clear(spans: spans) }
        Button("إضافة ملاحظة…") { labels.noteRequest = .init(spans: spans) }
        let targets = Array(Set(spans.compactMap(\.target))).sorted { (names[$0] ?? $0) < (names[$1] ?? $1) }
        if targets.count > 1 {
            Divider()
            ForEach(targets.prefix(12), id: \.self) { t in
                let part = spans.filter { $0.target == t }
                Menu(names[t] ?? t) {
                    Button("تشتت في هذه الفترة") { labels.set(.distraction, spans: part) }
                    Button("عمل في هذه الفترة") { labels.set(.work, spans: part) }
                    Button("إزالة التصنيف") { labels.clear(spans: part) }
                }
            }
        }
    }
}

/// Small tag for a label set by hand: «تشتت» in red or «عمل» in green.
struct LabelTag: View {
    let kind: ActivityLabel.Kind
    var body: some View {
        Text(kind == .distraction ? "تشتت" : "عمل").font(.caption2.weight(.semibold))
            .foregroundStyle(kind == .distraction ? .red : .green)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background((kind == .distraction ? Color.red : Color.green).opacity(0.15), in: Capsule())
    }
}

/// The «tag» button next to a row: the same choices as the right-click menu.
struct LabelMenuButton: View {
    let spans: [LabelSpan]
    var body: some View {
        Menu { LabelMenuItems(spans: spans) } label: { Image(systemName: "tag") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("صنّف هذا الوقت: تشتت أو عمل، في هذه الفترة فقط")
    }
}

/// Popup: a short note kept with the label (and the label itself when there was none).
struct LabelNoteEditor: View {
    let request: ActivityLabels.NoteRequest
    @Environment(\.closePopup) private var close
    @State private var note = ""
    @State private var kind: ActivityLabel.Kind = .distraction

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ملاحظة على هذا الوقت").font(Typo.heading(18))
            if let s = request.spans.map(\.start).min(), let e = request.spans.map(\.end).max() {
                Text(verbatim: "\u{2066}\(clockFormatter.string(from: s))–\(clockFormatter.string(from: e))\u{2069}")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Picker("التصنيف", selection: $kind) {
                Text("تشتت").tag(ActivityLabel.Kind.distraction)
                Text("عمل").tag(ActivityLabel.Kind.work)
            }
            .pickerStyle(.segmented)
            TextField("الملاحظة", text: $note, prompt: Text("مثلًا: بحث للسكربت، أو تصفّح بلا هدف"))
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            HStack {
                Spacer()
                Button("إلغاء") { close?() }
                Button("حفظ", action: save).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            let labels = ActivityLabels.shared
            kind = labels.current(request.spans) ?? .distraction
            note = request.spans.lazy.compactMap { s in
                labels.entries.first { $0.end > s.start && $0.start < s.end && $0.target == s.target }?.note
            }.first ?? ""
        }
    }

    private func save() {
        ActivityLabels.shared.setNote(note, spans: request.spans, kind: kind)
        close?()
    }
}

/// «تصنيفات يدوية»: the labels set by hand on this day, with their note and a delete button.
struct ManualLabelsList: View {
    let from: Date
    let to: Date
    @AppStorage("manualLabelsOpen") private var open = true

    var body: some View {
        let list = ActivityLabels.shared.entries(from: from, to: to)
        if !list.isEmpty {
            DisclosureGroup(isExpanded: $open) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(list) { l in row(l) }
                    }
                }
                .frame(maxHeight: 120)
            } label: {
                Label("تصنيفات يدوية (\(list.count))", systemImage: "tag").font(.callout.weight(.semibold))
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
        }
    }

    private func row(_ l: ActivityLabel) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: "\u{2066}\(clockFormatter.string(from: l.start))–\(clockFormatter.string(from: l.end))\u{2069}")
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
            if let t = l.target {
                if NSWorkspace.shared.urlForApplication(withBundleIdentifier: t) != nil {
                    AppIcon(bundleID: t, size: 14)
                } else {
                    SiteIcon(domain: t, size: 14)
                }
                Text(Self.name(t)).lineLimit(1)
            } else {
                Text("كل ما استُخدم").lineLimit(1)
            }
            LabelTag(kind: l.label)
            if let n = l.note { Text(n).foregroundStyle(.secondary).lineLimit(1) }
            Spacer()
            Button { ActivityLabels.shared.remove(l.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).foregroundStyle(.secondary).help("حذف هذا التصنيف")
        }
        .font(.callout)
    }

    /// App name for a bundle ID (or the domain as it is).
    static func name(_ t: String) -> String {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: t) {
            return FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "")
        }
        return t
    }
}
