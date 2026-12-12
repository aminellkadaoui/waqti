import SwiftUI

/// Alert choices for an event (minutes before it starts; nil = none).
enum EventAlert {
    static let choices: [Int?] = [nil, 0, 5, 10, 15, 30, 60, 120, 1440]

    static func label(_ m: Int?) -> String {
        switch m {
        case nil: String(localized: "بدون تنبيه")
        case 0: String(localized: "عند بدء الحدث")
        case 5: String(localized: "قبل 5 دقائق")
        case 10: String(localized: "قبل 10 دقائق")
        case 15: String(localized: "قبل 15 دقيقة")
        case 30: String(localized: "قبل 30 دقيقة")
        case 60: String(localized: "قبل ساعة")
        case 120: String(localized: "قبل ساعتين")
        case 1440: String(localized: "قبل يوم")
        case let m?: String(localized: "قبل \(m) دقيقة")
        }
    }
}

/// Tap on an event: what it is, when, which calendar; «تعديل» and «حذف الحدث» like Apple's.
struct EventDetailView: View {
    var event: CalEvent
    var onEdit: () -> Void
    @Environment(CalendarStore.self) private var calendar
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var error: String?

    private var editable: Bool {
        event.eventID != nil && (calendar.calendars.first { $0.id == event.calendarID }?.editable ?? false)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(event.title.isEmpty ? String(localized: "بدون عنوان") : event.title).font(.title2.weight(.bold))
                        if let l = event.location, !l.isEmpty { Text(l).foregroundStyle(.secondary) }
                        Text(verbatim: CalFmt.string(event.start, "EEEEdMMMMy")).padding(.top, 6)
                        Text(event.allDay ? String(localized: "طوال اليوم") : timeRange).foregroundStyle(.secondary).monospacedDigit()
                        if event.recurring { Label("يتكرر", systemImage: "repeat").font(.callout).foregroundStyle(.secondary) }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    LabeledContent("التقويم") {
                        HStack(spacing: 6) {
                            Circle().fill(event.color).frame(width: 10, height: 10)
                            Text(event.calendarTitle)
                        }
                    }
                    LabeledContent("التنبيه", value: EventAlert.label(event.alarmMinutes))
                }
                if let n = event.notes, !n.isEmpty {
                    Section("ملاحظات") { Text(n) }
                }
                if let error { Text(error).foregroundStyle(.red) }
                if editable {
                    Section {
                        Button("حذف الحدث", role: .destructive) { confirmDelete = true }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("تم") { dismiss() } }
                if editable { ToolbarItem(placement: .primaryAction) { Button("تعديل") { onEdit() } } }
            }
            .confirmationDialog("حذف الحدث", isPresented: $confirmDelete, titleVisibility: .visible) {
                if event.recurring {
                    Button("حذف هذا الحدث فقط", role: .destructive) { remove(future: false) }
                    Button("حذف كل الأحداث القادمة", role: .destructive) { remove(future: true) }
                } else {
                    Button("حذف الحدث", role: .destructive) { remove(future: false) }
                }
            }
        }
    }

    private var timeRange: String {
        let same = Calendar.current.isDate(event.start, inSameDayAs: event.end)
        let end = same ? clockFormatter.string(from: event.end) : CalFmt.string(event.end, "dMMM") + " " + clockFormatter.string(from: event.end)
        return String(localized: "من \(clockFormatter.string(from: event.start)) إلى \(end)")
    }

    private func remove(future: Bool) {
        guard let id = event.eventID else { return }
        do { try calendar.delete(id, at: event.start, future: future); dismiss() } catch { self.error = error.localizedDescription }
    }
}

/// New / edit event: title, place, all day, start and end, calendar, alert, notes.
struct EventEditor: View {
    @Environment(CalendarStore.self) private var calendar
    @Environment(\.dismiss) private var dismiss
    @State var draft: EventDraft
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("العنوان", text: $draft.title)
                    TextField("المكان", text: $draft.location)
                }
                Section {
                    Toggle("طوال اليوم", isOn: $draft.allDay)
                    DatePicker("يبدأ", selection: $draft.start, displayedComponents: draft.allDay ? [.date] : [.date, .hourAndMinute])
                    DatePicker("ينتهي", selection: $draft.end, in: draft.start..., displayedComponents: draft.allDay ? [.date] : [.date, .hourAndMinute])
                }
                .onChange(of: draft.start) { old, new in
                    // Moving the start keeps the length, as in Apple's Calendar.
                    draft.end = max(new, draft.end.addingTimeInterval(new.timeIntervalSince(old)))
                }
                Section {
                    Picker("التقويم", selection: $draft.calendarID) {
                        ForEach(calendar.editableCalendars) { c in
                            HStack {
                                Image(systemName: "circle.fill").foregroundStyle(c.color)
                                Text(verbatim: "\(c.title) · \(c.source)")
                            }
                            .tag(c.id)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    Picker("التنبيه", selection: $draft.alarmMinutes) {
                        ForEach(EventAlert.choices, id: \.self) { m in Text(EventAlert.label(m)).tag(m) }
                    }
                }
                TextField("ملاحظات", text: $draft.notes, axis: .vertical).lineLimit(3...8)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(draft.id == nil ? "حدث جديد" : "تعديل الحدث")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(draft.id == nil ? "إضافة" : "تم") {
                        do { try calendar.save(draft); dismiss() } catch { self.error = error.localizedDescription }
                    }
                    .fontWeight(.semibold)
                    .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// Tap on a prayer block: its times and status; mark it here (same log as «سجل الصلاة»).
struct PrayerBlockSheet: View {
    var block: PrayerBlock
    @Environment(PrayerLogStore.self) private var log
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let o = block.occ
        let state = log.state(o)
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("صلاة \(o.prayer.localizedName)").font(.title2.weight(.bold))
                    Spacer()
                    Text(state.label).font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(state.color.opacity(0.18), in: Capsule()).foregroundStyle(state.color)
                }
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow { Text("الاستعداد").foregroundStyle(.secondary); Text(verbatim: clockFormatter.string(from: block.start)).monospacedDigit() }
                    GridRow { Text("الأذان").foregroundStyle(.secondary); Text(verbatim: clockFormatter.string(from: o.date)).monospacedDigit() }
                    GridRow { Text("في وقتها حتى").foregroundStyle(.secondary); Text(verbatim: clockFormatter.string(from: block.end)).monospacedDigit() }
                }
                if o.date <= .now {
                    HStack(spacing: 8) {
                        mark("في وقتها", "checkmark.circle.fill", .green, state == .onTime) { log.set(o, prayed: true) }
                        mark("متأخرة", "clock.badge.exclamationmark", .orange, state == .late) { log.setLate(o) }
                        mark("لم أصلِّ", "xmark.circle.fill", .red, state == .missed && log.manual[o.id] == false) { log.set(o, prayed: false) }
                    }
                    .padding(.top, 4)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
        }
    }

    private func mark(_ title: LocalizedStringKey, _ icon: String, _ color: Color, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(on ? color : .secondary)
    }
}

/// «التقاويم»: every calendar on the phone by account, tap to show or hide it, plus the prayer times.
struct CalendarsSheet: View {
    @Environment(CalendarStore.self) private var calendar
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var calendar = calendar
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: $calendar.showPrayers) {
                        Label { Text("مواقيت الصلاة") } icon: { Image(systemName: "moon.stars.fill").foregroundStyle(.orange) }
                    }
                    .tint(.green)
                } header: { Text(verbatim: "وقتي") }
                if calendar.calendars.isEmpty {
                    Text("لا توجد تقاويم على هذا الجهاز.").foregroundStyle(.secondary)
                }
                ForEach(calendar.sources, id: \.name) { src in
                    Section(src.name) {
                        ForEach(src.calendars) { c in
                            let on = !calendar.hidden.contains(c.id)
                            Button {
                                if on { calendar.hidden.insert(c.id) } else { calendar.hidden.remove(c.id) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                        .font(.title3).foregroundStyle(c.color)
                                    Text(c.title).foregroundStyle(.primary)
                                    Spacer()
                                    if !c.editable { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary) }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Section {
                    Button("فتح الإعدادات") { calendar.openSettings() }
                } footer: {
                    Text("لا ترى حسابًا (Google أو Outlook)؟ أضفه في إعدادات الآيفون › التطبيقات › التقويم › حسابات التقويم، فيظهر هنا.")
                }
            }
            .navigationTitle("التقاويم")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(calendar.hidden.isEmpty ? "إخفاء الكل" : "إظهار الكل") {
                        calendar.hidden = calendar.hidden.isEmpty ? Set(calendar.calendars.map(\.id)) : []
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() }.fontWeight(.semibold) }
            }
        }
    }
}
