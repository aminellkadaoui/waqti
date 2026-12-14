import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Step 4 of the block editor («القفل»): one card per lock (icon, title, one sentence) and the chosen
// lock's settings; and the challenges that open a locked block (random text, math, password, reason).

struct LockStep: View {
    @Environment(PrayerStore.self) private var prayers
    @Environment(SyncFolder.self) private var sync
    @Binding var lock: BlockLock
    let original: BlockLock
    /// The block is locked now: only the same lock, made stricter.
    let locked: Bool
    let blockName: String

    @State private var usb: [USBKeys.Device] = []
    @State private var pw1 = ""
    @State private var pw2 = ""
    @State private var showReasons = false

    private let columns = [GridItem(.adaptive(minimum: 230), spacing: 10, alignment: .top)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("القفل يمنعك من إيقاف الحظر أو تخفيفه في لحظة ضعف. يبدأ عند تشغيل الحظر، ويمكنك دائمًا إضافة المزيد إلى حظر مقفل.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                ForEach(BlockLock.Kind.allCases, id: \.self) { k in card(k) }
            }
            settings
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
        }
        .sheet(isPresented: $showReasons) { ReasonsSheet().environment(\.layoutDirection, AppLanguage.direction).allStores() }
    }

    private func card(_ k: BlockLock.Kind) -> some View {
        let on = lock.kind == k
        return Button { choose(k) } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: BlockLock.symbol(k)).font(.title3).frame(width: 26, height: 26)
                    .foregroundStyle(on ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(BlockLock.title(k)).font(.headline).lineLimit(1)
                    Text(BlockLock.cardLine(k)).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
            .contentShape(Rectangle())
            .background(on ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: on ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .disabled(locked && k != original.kind)
        .opacity(locked && k != original.kind ? 0.45 : 1)
    }

    private func choose(_ k: BlockLock.Kind) {
        lock.kind = k
        if k == .qrCode && (lock.qrToken ?? "").isEmpty { lock.qrToken = QRUnlock.newToken() }
        if k == .usbKey { usb = USBKeys.connected() }
    }

    // MARK: Settings of the chosen lock

    @ViewBuilder private var settings: some View {
        switch lock.kind {
        case .none:
            Text("بدون قفل: تستطيع إيقاف الحظر متى شئت.").foregroundStyle(.secondary)
        case .restart:
            Text(BlockLock.explanation(.restart)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .timer:
            HStack {
                Text("مقفل حتى")
                // Date and time as two fields: in one right-to-left field they run together ("23:272026/12/12").
                let until = Binding(get: { lock.until ?? Date().addingTimeInterval(3600) }, set: { lock.until = $0 })
                let from = locked ? (original.until ?? Date()) : Date()
                DatePicker("مقفل حتى", selection: until, in: from..., displayedComponents: .date).labelsHidden().fixedSize()
                DatePicker("مقفل حتى", selection: until, in: from..., displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
                Button("أضف ساعة") { lock.until = max(lock.until ?? Date(), Date()).addingTimeInterval(3600) }
                Spacer()
            }
        case .randomText:
            Stepper("\(lock.textLength) حرف", value: $lock.textLength, in: (locked ? original.textLength : 10)...999, step: 10)
        case .range:
            HStack {
                DatePicker("من", selection: minutes(\.rangeStart), displayedComponents: .hourAndMinute)
                DatePicker("إلى", selection: minutes(\.rangeEnd), displayedComponents: .hourAndMinute)
                Spacer()
            }
            .disabled(locked)
        case .delay:
            Stepper("\(lock.delayMinutes) دقيقة", value: $lock.delayMinutes, in: (locked ? original.delayMinutes : 1)...1440, step: 5)
        case .math: mathSettings
        case .otherPassword: passwordSettings
        case .usbKey: usbSettings
        case .qrCode: qrSettings
        case .reason: reasonSettings
        case .prayer: prayerSettings
        }
    }

    private var mathSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("المستوى", selection: Binding(get: { lock.math }, set: { lock.mathLevel = $0 })) {
                ForEach(MathLevel.allCases) { l in Text(l.title).tag(l) }
            }
            .pickerStyle(.segmented).frame(width: 320)
            .disabled(locked && original.math == .hard)
            Text("مثال: \(lock.math.example)").font(.callout).foregroundStyle(.secondary).environment(\.layoutDirection, AppLanguage.direction)
            Stepper("\(lock.mathProblems) مسائل", value: Binding(get: { lock.mathProblems }, set: { lock.mathCount = $0 }),
                    in: (locked ? original.mathProblems : 1)...30)
            Text("أي خطأ يعيدك إلى البداية بمسائل جديدة، والنسخ واللصق ممنوعان.").font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var passwordSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            if locked {
                Label("كلمة السر محفوظة. لا تتغير ما دام الحظر مقفلًا.", systemImage: "checkmark.seal").foregroundStyle(.secondary)
            } else {
                Text("أعطِ الجهاز لصديق أو لأحد من أهلك ليكتب كلمة سرّ لا تعرفها، مرتين. لا يحفظ وقتي الكلمة نفسها، بل بصمتها المشفّرة فقط.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    SecureField("كلمة السر", text: $pw1).textFieldStyle(.roundedBorder).frame(width: 200)
                    SecureField("أعد كتابتها", text: $pw2).textFieldStyle(.roundedBorder).frame(width: 200)
                    Button("احفظ كلمة السر") {
                        LockPassword.set(pw1, on: &lock)
                        pw1 = ""; pw2 = ""
                    }
                    .disabled(!LockPassword.acceptable(pw1, pw2))
                }
                .environment(\.layoutDirection, AppLanguage.direction)
                if !pw2.isEmpty && pw1 != pw2 { Text("الكلمتان مختلفتان.").font(.callout).foregroundStyle(.orange) }
                if lock.passwordHash != nil {
                    Label("تم حفظ بصمة كلمة السر.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Text("4 أحرف على الأقل.").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var usbSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let s = lock.usbSerial, !s.isEmpty {
                Label("المفتاح: \(lock.usbName ?? "USB")", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
            if locked {
                Text("لا يتغير المفتاح ما دام الحظر مقفلًا.").foregroundStyle(.secondary)
            } else {
                Text("وصّل جوالك (أو أي فلاشة USB) بالكيبل، ثم اختره. بعدها لا يُفتح القفل إلا وهو موصول، فضعه بعيدًا عن الغرفة.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if usb.isEmpty {
                    Text("لا يوجد جهاز USB برقم تسلسلي موصول الآن.").foregroundStyle(.orange)
                }
                ForEach(usb) { d in
                    let on = lock.usbSerial == d.serial
                    Button { lock.usbSerial = d.serial; lock.usbName = d.name } label: {
                        HStack {
                            Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Color.accentColor : .secondary)
                            Image(systemName: d.name.lowercased().contains("iphone") ? "iphone" : "externaldrive")
                            Text(verbatim: d.name)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Button("تحديث القائمة") { usb = USBKeys.connected() }
            }
        }
        .onAppear { if !locked { usb = USBKeys.connected() } }
    }

    @ViewBuilder private var qrSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            if sync.lan.devices.isEmpty {
                Label("اربط آيفون أولًا من الإعدادات › المزامنة مع الآيفون: هو الذي يمسح الرمز.", systemImage: "iphone.slash").foregroundStyle(.orange)
            }
            if locked && original.kind == .qrCode {
                Text("الرمز مخفي ما دام الحظر مقفلًا. امسح النسخة التي ألصقتها بتطبيق وقتي في الآيفون.").foregroundStyle(.secondary)
            } else if let t = lock.qrToken, let img = LANSyncServer.qrImage(LANWire.unlockQR(t), size: 150) {
                HStack(alignment: .top, spacing: 14) {
                    Image(nsImage: img).interpolation(.none).resizable().frame(width: 150, height: 150)
                        .padding(6).background(.white, in: RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 8) {
                        Text("اطبعه أو صوّره وألصقه بعيدًا").font(.headline)
                        Text("مثلًا في المطبخ. لفتح القفل تذهب إليه وتمسحه بتطبيق وقتي في الآيفون («من الماك» › «افتح قفل الحظر»)، فيُفتح الماك عبر Wi-Fi. لن يظهر الرمز هنا بعد قفل الحظر.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("طباعة…") { QRPrint.print(token: t, block: blockName) }
                            Button("حفظ صورة…") { QRPrint.save(token: t, block: blockName) }
                            Button("رمز جديد") { lock.qrToken = QRUnlock.newToken() }
                        }
                    }
                }
            }
        }
    }

    private var reasonSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Stepper("\(lock.minWords) كلمة على الأقل", value: Binding(get: { lock.minWords }, set: { lock.reasonWords = $0 }),
                    in: (locked ? original.minWords : 5)...300, step: 5)
            Text("تكتب السبب بيدك، بلا نسخ ولصق. ترى أعذارك السابقة أمامك، فتعرف هل هي حاجة حقيقية.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("أسبابك السابقة") { showReasons = true }
        }
    }

    @ViewBuilder private var prayerSettings: some View {
        if let next = prayers.occurrences().first(where: { $0.date > Date() }) {
            Text("إن شغّلته الآن، يُفتح بعد أن تسجّل صلاة \(next.prayer.localizedName) (\(BlockStatus.when(next.date, now: Date()))) في سجل الصلاة.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            Label("لا توجد مواقيت صلاة قادمة: أضفها أولًا، وإلا لن يُفتح هذا القفل.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
    }

    private func minutes(_ kp: WritableKeyPath<BlockLock, Int>) -> Binding<Date> {
        let day = Calendar.current.startOfDay(for: .now)
        return Binding(
            get: { day.addingTimeInterval(TimeInterval(lock[keyPath: kp] * 60)) },
            set: { d in
                let c = Calendar.current
                lock[keyPath: kp] = c.component(.hour, from: d) * 60 + c.component(.minute, from: d)
            })
    }

    /// Why this lock can't be saved yet (nil = fine).
    static func problem(_ l: BlockLock, prayers: PrayerStore) -> String? {
        switch l.kind {
        case .otherPassword where (l.passwordHash ?? "").isEmpty: String(localized: "اطلب من الشخص الآخر أن يكتب كلمة السر ويحفظها أولًا.")
        case .usbKey where (l.usbSerial ?? "").isEmpty: String(localized: "اختر الجوال أو الفلاشة التي تكون مفتاح القفل.")
        case .qrCode where (l.qrToken ?? "").isEmpty: String(localized: "أنشئ رمز QR أولًا.")
        case .prayer where !prayers.occurrences().contains(where: { $0.date > Date() }): String(localized: "لا توجد مواقيت صلاة قادمة: أضفها أولًا.")
        default: nil
        }
    }
}

// MARK: - Printing the QR code

enum QRPrint {
    private static func page(token: String, block: String) -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 500))
        let img = NSImageView(frame: NSRect(x: 60, y: 140, width: 300, height: 300))
        img.image = LANSyncServer.qrImage(LANWire.unlockQR(token), size: 300)
        img.imageScaling = .scaleProportionallyUpOrDown
        let title = NSTextField(labelWithString: String(localized: "وقتي · افتح قفل «\(block)»"))
        title.font = .boldSystemFont(ofSize: 18); title.alignment = .center
        title.frame = NSRect(x: 10, y: 450, width: 400, height: 30)
        let hint = NSTextField(wrappingLabelWithString: String(localized: "امسحه بتطبيق وقتي في الآيفون: «من الماك» › «افتح قفل الحظر»."))
        hint.alignment = .center; hint.frame = NSRect(x: 20, y: 70, width: 380, height: 50)
        for s in [img, title, hint] as [NSView] { v.addSubview(s) }
        return v
    }

    static func print(token: String, block: String) {
        let op = NSPrintOperation(view: page(token: token, block: block))
        op.printInfo.horizontalPagination = .fit
        op.printInfo.isHorizontallyCentered = true
        op.run()
    }

    static func save(token: String, block: String) {
        let p = NSSavePanel()
        p.allowedContentTypes = [.png]
        p.nameFieldStringValue = "Waqti QR – \(block).png"
        guard p.runModal() == .OK, let url = p.url else { return }
        let v = page(token: token, block: block)
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        rep.size = v.bounds.size
        v.cacheDisplay(in: v.bounds, to: rep)
        // White paper behind the code.
        let out = NSImage(size: v.bounds.size)
        out.lockFocus()
        NSColor.white.setFill(); v.bounds.fill()
        rep.draw(in: v.bounds)
        out.unlockFocus()
        if let tiff = out.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: url, options: .atomic)
        }
    }
}

// MARK: - Opening a locked block

/// The challenge before a locked block can be changed: random text, math problems, the other person's
/// password, or a written reason. Typing fields refuse paste, drop and big insertions.
struct UnlockSheet: View {
    @Environment(BlockEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    let blockID: UUID
    let onUnlock: () -> Void

    @State private var kind: BlockLock.Kind = .randomText
    @State private var lock = BlockLock()
    @State private var name = ""
    @State private var target = ""
    @State private var typed = ""
    @State private var problems: [MathProblem] = []
    @State private var index = 0
    @State private var message: String?
    @State private var password = ""
    @State private var showReasons = false

    var body: some View {
        VStack(spacing: 12) {
            switch kind {
            case .math: mathView
            case .otherPassword: passwordView
            case .reason: reasonView
            default: textView
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear(perform: load)
        .sheet(isPresented: $showReasons) { ReasonsSheet().environment(\.layoutDirection, AppLanguage.direction).allStores() }
    }

    private func load() {
        guard let b = engine.blocks.first(where: { $0.id == blockID }) else { return }
        lock = b.lock; name = b.name; kind = b.lock.kind
        target = LockCheck.randomText(b.lock.textLength)
        problems = MathChallenge.problems(b.lock.math, count: b.lock.mathProblems)
    }

    private func open() { onUnlock(); dismiss() }

    private func buttons(_ title: LocalizedStringKey, enabled: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Button("إلغاء") { dismiss() }.keyboardShortcut(.cancelAction)
            Spacer()
            Button(title, action: action).buttonStyle(.borderedProminent).disabled(!enabled)
        }
    }

    // Random text

    private var textView: some View {
        VStack(spacing: 12) {
            Text("اكتب النص كما هو تمامًا لفتح القفل").font(Typo.heading(18))
            Text("اكتبه بيدك حرفًا حرفًا: النسخ واللصق لا يعملان.").font(.callout).foregroundStyle(.secondary)
            Text(verbatim: target).font(.system(.body, design: .monospaced)).textSelection(.disabled)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityHidden(true)
            TypeOnlyField(text: $typed).frame(height: 90)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                .environment(\.layoutDirection, .leftToRight)
            Text(verbatim: "\(zip(typed, target).prefix { $0 == $1 }.count) / \(target.count)").foregroundStyle(.secondary).monospacedDigit()
            buttons("فتح", enabled: typed == target, action: open)
        }
    }

    // Math

    private var mathView: some View {
        VStack(spacing: 12) {
            Text("حلّ المسائل لفتح القفل").font(Typo.heading(18))
            Text("مسألة \(min(index + 1, problems.count)) من \(problems.count). أي خطأ يعيدك إلى البداية.").font(.callout).foregroundStyle(.secondary)
            if index < problems.count {
                Text(verbatim: problems[index].text + " = ?")
                    .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                    .textSelection(.disabled).environment(\.layoutDirection, .leftToRight)
                    .padding(.vertical, 6)
            }
            TypeOnlyField(text: $typed, onSubmit: checkMath).frame(width: 220, height: 34)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                .environment(\.layoutDirection, .leftToRight)
            if let message { Text(message).foregroundStyle(.orange).font(.callout) }
            buttons("تحقّق", enabled: MathChallenge.parse(typed) != nil, action: checkMath)
        }
    }

    private func checkMath() {
        guard index < problems.count else { return }
        if MathChallenge.isCorrect(typed, problems[index]) {
            typed = ""; message = nil; index += 1
            if index >= problems.count { open() }
        } else {
            problems = MathChallenge.problems(lock.math, count: lock.mathProblems)
            index = 0; typed = ""
            message = String(localized: "خطأ. تبدأ من جديد بمسائل أخرى.")
        }
    }

    // Password from another person

    private var passwordView: some View {
        VStack(spacing: 12) {
            Text("كلمة سرّ من شخص آخر").font(Typo.heading(18))
            Text("نادِ الشخص الذي وضع كلمة السر ليكتبها هنا.").font(.callout).foregroundStyle(.secondary)
            SecureField("كلمة السر", text: $password).textFieldStyle(.roundedBorder).frame(width: 280).onSubmit(checkPassword)
            if let message { Text(message).foregroundStyle(.orange).font(.callout) }
            buttons("فتح", enabled: !password.isEmpty, action: checkPassword)
        }
    }

    private func checkPassword() {
        if LockPassword.verify(password, lock: lock) { open() }
        else { password = ""; message = String(localized: "كلمة السر غير صحيحة.") }
    }

    // Reason

    private var reasonView: some View {
        let n = ReasonCheck.words(typed)
        return VStack(alignment: .leading, spacing: 12) {
            Text("اكتب لماذا تريد فتحه").font(Typo.heading(18))
            Text("لماذا تريد فتح «\(name)» الآن؟ اكتب \(lock.minWords) كلمة على الأقل، بيدك. يُحفظ ما تكتبه في «أسبابك السابقة».")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TypeOnlyField(text: $typed).frame(height: 120)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            HStack {
                Text("\(n) / \(lock.minWords) كلمة").monospacedDigit().foregroundStyle(n >= lock.minWords ? .green : .secondary)
                Spacer()
                Button("أسبابك السابقة") { showReasons = true }.buttonStyle(.link)
            }
            buttons("فتح", enabled: n >= lock.minWords) {
                ReasonLog.append(UnlockReason(date: Date(), block: name, text: typed.trimmingCharacters(in: .whitespacesAndNewlines)))
                open()
            }
        }
    }
}

/// «أسبابك السابقة»: every reason typed to open a lock, newest first.
struct ReasonsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reasons: [UnlockReason] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("أسبابك السابقة").font(Typo.heading(20))
            Text("ما كتبته كل مرة فتحت فيها قفلًا. اقرأه: هل كانت حاجة حقيقية؟").font(.callout).foregroundStyle(.secondary)
            if reasons.isEmpty {
                Text("لم تكتب أي سبب بعد.").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 30)
            } else {
                List(reasons) { r in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(verbatim: r.block).font(.headline)
                            Spacer()
                            Text(Self.date.string(from: r.date)).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(verbatim: r.text).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 3)
                }
                .frame(height: 320)
            }
            HStack { Spacer(); Button("تم") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { reasons = ReasonLog.load().reversed() }
    }

    private static let date: DateFormatter = { let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "d MMM yyyy · HH:mm"; return f }()
}

/// A plain text box that only accepts typing (no paste, drag-and-drop, services or big insertions).
/// `onSubmit`: Return submits instead of starting a new line.
struct TypeOnlyField: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: (() -> Void)? = nil

    final class TypeOnlyTextView: NSTextView {
        var onSubmit: (() -> Void)?
        override func paste(_ sender: Any?) { NSSound.beep() }
        override func pasteAsPlainText(_ sender: Any?) { NSSound.beep() }
        override func pasteAsRichText(_ sender: Any?) { NSSound.beep() }
        override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [] }
        override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool { false }
        override func insertNewline(_ sender: Any?) {
            if let onSubmit { onSubmit() } else { super.insertNewline(sender) }
        }
        override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
            let old = string
            let new = (old as NSString).replacingCharacters(in: range, with: replacementString ?? "")
            guard UnlockTyping.accepts(old: old, new: new) else { NSSound.beep(); return false }
            return super.shouldChangeText(in: range, replacementString: replacementString)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TypeOnlyField
        init(_ p: TypeOnlyField) { parent = p }
        func textDidChange(_ n: Notification) { if let tv = n.object as? NSTextView { parent.text = tv.string } }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let tv = TypeOnlyTextView()
        tv.isRichText = false
        tv.allowsUndo = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.font = onSubmit != nil ? .monospacedDigitSystemFont(ofSize: 18, weight: .regular)
                                  : .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        tv.unregisterDraggedTypes()
        tv.delegate = context.coordinator
        tv.onSubmit = onSubmit
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        let sv = NSScrollView()
        sv.documentView = tv
        sv.hasVerticalScroller = onSubmit == nil
        sv.drawsBackground = false
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if let tv = sv.documentView as? TypeOnlyTextView {
            tv.onSubmit = onSubmit
            if tv.string != text { tv.string = text }
        }
    }
}
