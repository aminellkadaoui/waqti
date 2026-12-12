import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Which sound plays for each kind of reminder. Stored in UserDefaults; "adhanFile" plays the
/// audio file the user chose (a full adhan recording), "none" is silent, anything else is a macOS sound.
enum SoundPrefs {
    enum Slot: String, CaseIterable, Identifiable {
        case adhan, prep, other
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self { case .adhan: "عند الأذان"; case .prep: "قبل الأذان (الاستعداد)"; case .other: "باقي الإشعارات" }
        }
        /// Waqti's own soft sounds (Resources/Sounds). Only the defaults changed: a value the user picked stays.
        var defaultValue: String { switch self { case .adhan: "waqti-adhan-chime"; case .prep: "waqti-soft-bell"; case .other: "waqti-calm" } }
    }

    /// Sounds made for Waqti (scripts/sounds/make-sounds.py, no third-party audio), shown first in the pickers.
    static let bundledSounds: [(id: String, title: LocalizedStringKey)] = [
        ("waqti-soft-bell", "جرس ناعم"),
        ("waqti-calm", "تنبيه هادئ"),
        ("waqti-adhan-chime", "نغمة الأذان القصيرة"),
    ]

    static let systemSounds = ["Glass", "Hero", "Submarine", "Ping", "Purr", "Tink", "Pop", "Funk", "Blow", "Bottle", "Frog", "Morse", "Sosumi", "Basso"]

    struct Preset: Identifiable {
        let id: String; let title: LocalizedStringKey; let values: [Slot: String]
    }
    static let presets: [Preset] = [
        Preset(id: "default", title: "الافتراضي", values: [.adhan: Slot.adhan.defaultValue, .prep: Slot.prep.defaultValue, .other: Slot.other.defaultValue]),
        Preset(id: "adhan", title: "أذان كامل", values: [.adhan: "adhanFile", .prep: Slot.prep.defaultValue, .other: Slot.other.defaultValue]),
        Preset(id: "strong", title: "تنبيه قوي", values: [.adhan: "Hero", .prep: "Submarine", .other: "Ping"]),
        Preset(id: "calm", title: "هادئ", values: [.adhan: "waqti-soft-bell", .prep: "waqti-calm", .other: "none"]),
        Preset(id: "silent", title: "بلا صوت", values: [.adhan: "none", .prep: "none", .other: "none"]),
    ]

    static func value(_ s: Slot) -> String { UserDefaults.standard.string(forKey: "sound." + s.rawValue) ?? s.defaultValue }
    static func set(_ s: Slot, _ v: String) { UserDefaults.standard.set(v, forKey: "sound." + s.rawValue) }
    static func apply(_ p: Preset) { for (k, v) in p.values { set(k, v) } }

    static var adhanFileURL: URL? {
        let dir = PrayerStore.defaultFolder.appendingPathComponent("sounds")
        return (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?.first { $0.lastPathComponent.hasPrefix("adhan.") }
    }

    private static var playing: NSSound?

    static func play(_ s: Slot) { play(value: value(s)) }

    static func play(value v: String) {
        stop()
        switch v {
        case "none": return
        case "adhanFile":
            if let u = adhanFileURL, let snd = NSSound(contentsOf: u, byReference: true) { playing = snd; snd.play() }
            else { play(value: Slot.adhan.defaultValue) }
        case _ where v.hasPrefix("waqti-"):
            if let u = bundledURL(v), let snd = NSSound(contentsOf: u, byReference: true) { playing = snd; snd.play() }
            else { playing = NSSound(named: "Glass"); playing?.play() }   // `swift run` has no app bundle
        default:
            playing = NSSound(named: NSSound.Name(v)); playing?.play()
        }
    }

    static func bundledURL(_ id: String) -> URL? { Bundle.main.url(forResource: id, withExtension: "wav") }

    static func stop() { playing?.stop(); playing = nil }

    /// Copy a chosen audio file into Waqti's folder so it keeps working if the original moves.
    static func importAdhan() -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.message = String(localized: "اختر ملف صوت الأذان (mp3 أو m4a أو wav)")
        guard panel.runModal() == .OK, let src = panel.url else { return false }
        let dir = PrayerStore.defaultFolder.appendingPathComponent("sounds")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let old = adhanFileURL { try? FileManager.default.removeItem(at: old) }
        let dst = dir.appendingPathComponent("adhan." + (src.pathExtension.isEmpty ? "m4a" : src.pathExtension))
        do { try FileManager.default.copyItem(at: src, to: dst); return true } catch { return false }
    }
}

/// Settings › «الأصوات»
struct SoundSettings: View {
    @State private var tick = 0
    var body: some View {
        let _ = tick
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("مجموعة جاهزة").foregroundStyle(.secondary)
                ForEach(SoundPrefs.presets) { p in
                    Button(p.title) { SoundPrefs.apply(p); tick += 1 }
                }
            }
            ForEach(SoundPrefs.Slot.allCases) { slot in
                HStack {
                    Text(slot.title).frame(width: 170, alignment: .leading)
                    Picker("", selection: Binding(get: { SoundPrefs.value(slot) }, set: { SoundPrefs.set(slot, $0); tick += 1; SoundPrefs.play(value: $0) })) {
                        Text("بلا صوت").tag("none")
                        if slot == .adhan { Text("أذان كامل (ملفك)").tag("adhanFile") }
                        Divider()
                        ForEach(SoundPrefs.bundledSounds, id: \.id) { Text($0.title).tag($0.id) }
                        Divider()
                        ForEach(SoundPrefs.systemSounds, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(width: 200)
                    Button { SoundPrefs.play(slot) } label: { Image(systemName: "play.fill") }.help(String(localized: "استمع"))
                    Button { SoundPrefs.stop() } label: { Image(systemName: "stop.fill") }.help(String(localized: "أوقف الصوت"))
                }
            }
            HStack {
                Button("اختر ملف الأذان…") { if SoundPrefs.importAdhan() { SoundPrefs.set(.adhan, "adhanFile"); tick += 1 } }
                Text(SoundPrefs.adhanFileURL.map { $0.lastPathComponent } ?? String(localized: "لم تختر ملفًا بعد"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("استعادة الافتراضي") { SoundPrefs.apply(SoundPrefs.presets[0]); tick += 1 }
            }
            Text("صوت الأذان يعمل حتى إن كانت نافذة وقتي مغلقة. يتوقف عند الضغط على «صلّيت».")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
