import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Timing-style Reports screen: report preview (outline) + inspector with preset, grouping, options and export.
struct ReportsView: View {
    @Environment(ActivityTracker.self) private var tracker

    enum Preset: String, CaseIterable, Identifiable {
        case timesheet = "جدول وقت حسب اليوم", perApp = "الوقت لكل تطبيق", perSite = "الوقت لكل موقع", raw = "كل النشاطات الخام"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .timesheet: String(localized: "جدول الوقت حسب اليوم")
            case .perApp: String(localized: "الوقت لكل تطبيق")
            case .perSite: String(localized: "الوقت لكل موقع")
            case .raw: String(localized: "كل النشاطات الخام")
            }
        }
    }

    enum FileFormat: String, CaseIterable, Identifiable {
        case csv = "CSV", html = "HTML"
        var id: String { rawValue }
        var type: UTType { self == .csv ? .commaSeparatedText : .html }
        var ext: String { self == .csv ? "csv" : "html" }
    }

    /// `nil` in "Then by" means no second level.
    @State private var range = DateRangePreset.last7.range()
    @State private var preset: Preset = .timesheet
    @State private var groupBy: Report.GroupKey = .day
    @State private var thenBy: Report.GroupKey? = .app
    @State private var showTimespans = false
    @State private var includeShort = false
    @State private var format: FileFormat = .csv
    @State private var events: [ActivityEvent] = []
    @State private var loadedRevision = 0
    @State private var exportError: String?

    private var nodes: [ReportNode] {
        switch preset {
        case .raw:
            return Report.raw(events, includeShort: includeShort)
        case .perSite:
            return Report.build(events.filter { $0.domain != nil }, group: groupBy, then: thenBy, includeShort: includeShort)
        default:
            return Report.build(events, group: groupBy, then: thenBy, includeShort: includeShort)
        }
    }

    private var reportTitle: String { String(localized: "تقرير: \(DateRangePreset.title(for: range))") }

    var body: some View {
        let nodes = nodes
        HStack(spacing: 0) {
            preview(nodes).frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            inspector(nodes).frame(width: 240)
        }
        .toolbar {
            ToolbarItem(placement: .principal) { DateRangeControl(range: $range) }
        }
        .onAppear(perform: reload)
        .onChange(of: range) { reload() }
        .onChange(of: tracker.revision) {
            if range.contains(.now), abs(tracker.revision - loadedRevision) >= 30 { reload() }
        }
        .onChange(of: preset) { apply(preset) }
        .alert("تعذّر حفظ الملف", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("حسنًا", role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
    }

    private func reload() {
        loadedRevision = tracker.revision
        let end = min(range.end, .now)
        events = end > range.start ? ((try? tracker.db?.events(from: range.start, to: end)) ?? []) : []
    }

    private func apply(_ p: Preset) {
        switch p {
        case .timesheet: groupBy = .day; thenBy = .app; showTimespans = false
        case .perApp: groupBy = .app; thenBy = .item; showTimespans = false
        case .perSite: groupBy = .item; thenBy = nil; showTimespans = false
        case .raw: showTimespans = true
        }
    }

    // MARK: Preview

    @ViewBuilder
    private func preview(_ nodes: [ReportNode]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(reportTitle): \(durationText(Report.total(nodes)))")
                .font(Typo.heading(22))
                .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            if nodes.isEmpty {
                ContentUnavailableView {
                    Label("لا يوجد شيء في هذا التقرير", systemImage: "doc.text")
                } description: {
                    Text(preset == .perSite && !events.isEmpty
                         ? "لا توجد مواقع مسجّلة في هذه الفترة. يمكنك تشغيل تتبع المواقع من الإعدادات."
                         : "اختر فترة أخرى من الأعلى.")
                }
                .frame(maxHeight: .infinity)
            } else {
                List(nodes, children: \.children) { n in
                    HStack(spacing: 8) {
                        Text(durationText(n.duration))
                            .monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 64, alignment: .trailing)
                        Text(n.title).lineLimit(1)
                            .fontWeight(n.children != nil ? .medium : .regular)
                            .foregroundStyle(n.title == Report.shortLabel ? .secondary : .primary)
                        if let d = n.detail, !d.isEmpty {
                            Text(d).lineLimit(1).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if showTimespans {
                            Text(Report.timespan(n)).monospacedDigit().foregroundStyle(.secondary).font(.callout)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    // MARK: Inspector

    private func inspector(_ nodes: [ReportNode]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                section("القالب") {
                    Picker("القالب", selection: $preset) {
                        ForEach(Preset.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                }

                if preset != .raw {
                    section("التجميع حسب") {
                        Picker("التجميع حسب", selection: $groupBy) {
                            ForEach(Report.GroupKey.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                    }
                    section("ثم حسب") {
                        Picker("ثم حسب", selection: $thenBy) {
                            Text("بدون").tag(Report.GroupKey?.none)
                            ForEach(Report.GroupKey.allCases.filter { $0 != groupBy }) { Text($0.title).tag(Optional($0)) }
                        }
                        .labelsHidden()
                    }
                }

                section("يشمل") {
                    Toggle("اعرض الأوقات من–إلى", isOn: $showTimespans)
                    Toggle("اعرض العناصر الأقل من 5 د", isOn: $includeShort)
                }

                section("صيغة الملف") {
                    Picker("صيغة الملف", selection: $format) {
                        ForEach(FileFormat.allCases) { Text(verbatim: $0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }

                Button {
                    export(nodes)
                } label: {
                    Text("تصدير…").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(nodes.isEmpty)
            }
            .padding(14)
        }
        .onChange(of: groupBy) { if thenBy == groupBy { thenBy = nil } }
        .background(.background.secondary)
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    // MARK: Export

    private func export(_ nodes: [ReportNode]) {
        let title = "\(reportTitle): \(durationText(Report.total(nodes)))"
        let text = format == .csv
            ? Report.csv(nodes, timespans: showTimespans)
            : Report.html(nodes, title: title, timespans: showTimespans)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.type]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = String(localized: "تقرير وقتي - \(DateRangePreset.title(for: range))") + ".\(format.ext)"
            .replacingOccurrences(of: "/", with: "-")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                exportError = error.localizedDescription
            }
        }
    }
}
