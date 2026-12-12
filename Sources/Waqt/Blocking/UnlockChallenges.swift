import CommonCrypto
import Foundation
import IOKit

// The newer locks (BlockLock.Kind math…prayer): pure, tested rules, plus the USB lookup (IOKit).

// MARK: - Math problems

enum MathLevel: String, Codable, CaseIterable, Identifiable {
    case easy, medium, hard
    var id: String { rawValue }
    var title: String {
        switch self {
        case .easy: String(localized: "سهلة")
        case .medium: String(localized: "متوسطة")
        case .hard: String(localized: "صعبة")
        }
    }
    var example: String {
        switch self {
        case .easy: "47 + 38"
        case .medium: "47 × 38"
        case .hard: "(47 × 38) − 129"
        }
    }
}

struct MathProblem: Equatable {
    var text: String
    var answer: Int
}

/// Built-in templates per level. Easy: add or subtract two 2-digit numbers. Medium: multiply two 2-digit
/// numbers, or add/subtract 3-digit ones. Hard: two steps ((a × b) ± c) or a division with a whole result.
enum MathChallenge {
    static func problems<R: RandomNumberGenerator>(_ level: MathLevel, count: Int, using rng: inout R) -> [MathProblem] {
        (0..<max(1, count)).map { _ in problem(level, using: &rng) }
    }

    static func problems(_ level: MathLevel, count: Int) -> [MathProblem] {
        var g = SystemRandomNumberGenerator()
        return problems(level, count: count, using: &g)
    }

    static func problem<R: RandomNumberGenerator>(_ level: MathLevel, using g: inout R) -> MathProblem {
        func n(_ r: ClosedRange<Int>) -> Int { Int.random(in: r, using: &g) }
        switch level {
        case .easy:
            let a = n(10...99), b = n(10...99)
            if Bool.random(using: &g) { return MathProblem(text: "\(a) + \(b)", answer: a + b) }
            let (x, y) = (max(a, b), min(a, b))
            return MathProblem(text: "\(x) − \(y)", answer: x - y)
        case .medium:
            switch n(0...2) {
            case 0:
                let a = n(12...99), b = n(12...99)
                return MathProblem(text: "\(a) × \(b)", answer: a * b)
            case 1:
                let a = n(100...999), b = n(100...999)
                return MathProblem(text: "\(a) + \(b)", answer: a + b)
            default:
                let a = n(100...999), b = n(100...999)
                let (x, y) = (max(a, b), min(a, b))
                return MathProblem(text: "\(x) − \(y)", answer: x - y)
            }
        case .hard:
            switch n(0...2) {
            case 0:
                let a = n(12...99), b = n(12...99), c = n(100...min(999, a * b - 1))
                return MathProblem(text: "(\(a) × \(b)) − \(c)", answer: a * b - c)
            case 1:
                let a = n(12...99), b = n(12...99), c = n(100...999)
                return MathProblem(text: "(\(a) × \(b)) + \(c)", answer: a * b + c)
            default:
                let b = n(12...29), q = n(12...49)
                return MathProblem(text: "\(b * q) ÷ \(b)", answer: q)
            }
        }
    }

    /// Evaluates a problem's text (to check the templates): numbers, + − × ÷ and one pair of brackets.
    static func evaluate(_ text: String) -> Int? {
        let t = text.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
        let parts = t.split(separator: " ").map(String.init)
        guard parts.count % 2 == 1, var acc = Int(parts[0]) else { return nil }
        var i = 1
        while i + 1 < parts.count {
            guard let v = Int(parts[i + 1]) else { return nil }
            switch parts[i] {
            case "+": acc += v
            case "−", "-": acc -= v
            case "×": acc *= v
            case "÷": guard v != 0, acc % v == 0 else { return nil }; acc /= v
            default: return nil
            }
            i += 2
        }
        return acc
    }

    /// The typed answer as a number: Western or Arabic-Indic digits, an optional minus sign, spaces ignored.
    static func parse(_ typed: String) -> Int? {
        var s = ""
        for ch in typed where !ch.isWhitespace {
            if let d = ch.wholeNumberValue, ch.isNumber { s += String(d) }
            else if ch == "-" || ch == "−", s.isEmpty { s = "-" }
            else { return nil }
        }
        return Int(s)
    }

    static func isCorrect(_ typed: String, _ p: MathProblem) -> Bool { parse(typed) == p.answer }
}

// MARK: - Password from another person (PBKDF2-SHA256)

enum LockPassword {
    static let rounds = 150_000
    static let minLength = 4

    /// Hex PBKDF2-SHA256 of the password (Unicode-normalized, so the same word typed on any keyboard matches).
    static func hash(_ password: String, saltHex: String, rounds: Int) -> String {
        let pw = Array(password.precomposedStringWithCanonicalMapping.utf8)
        let salt = bytes(hex: saltHex)
        var out = [UInt8](repeating: 0, count: 32)
        let status = pw.withUnsafeBufferPointer { p in
            p.baseAddress!.withMemoryRebound(to: CChar.self, capacity: max(1, pw.count)) { pwPtr in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pwPtr, pw.count, salt, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &out, out.count)
            }
        }
        guard status == kCCSuccess else { return "" }
        return LANWire.hex(out)
    }

    /// Fills the lock with a new salt and the hash of `password` (the password itself is not kept).
    static func set(_ password: String, on lock: inout BlockLock) {
        let salt = LANWire.hex((0..<16).map { _ in UInt8.random(in: 0...255) })
        lock.passwordSalt = salt
        lock.passwordRounds = rounds
        lock.passwordHash = hash(password, saltHex: salt, rounds: rounds)
    }

    static func verify(_ password: String, lock: BlockLock) -> Bool {
        guard !password.isEmpty, let h = lock.passwordHash, let salt = lock.passwordSalt, !h.isEmpty else { return false }
        return LANWire.equalHex(hash(password, saltHex: salt, rounds: lock.passwordRounds ?? rounds), h)
    }

    /// Typed twice by the other person: both the same and long enough.
    static func acceptable(_ a: String, _ b: String) -> Bool { a == b && a.count >= minLength }

    static func bytes(hex: String) -> [UInt8] {
        var out: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex, let j = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex) {
            if let b = UInt8(hex[i..<j], radix: 16) { out.append(b) }
            i = j
        }
        return out
    }
}

// MARK: - QR code in another room

enum QRUnlock {
    static func newToken() -> String { LANWire.hex((0..<16).map { _ in UInt8.random(in: 0...255) }) }

    /// Does the scanned token open this lock? (constant-time compare)
    static func matches(_ lock: BlockLock, token: String) -> Bool {
        guard lock.kind == .qrCode, let t = lock.qrToken, !t.isEmpty, t.count == token.count else { return false }
        return LANWire.equalHex(t, token.lowercased())
    }
}

// MARK: - «اكتب لماذا تريد فتحه»

enum ReasonCheck {
    /// Words with at least 2 letters (numbers and single letters don't count), in any script.
    static func words(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || ($0.isPunctuation && $0 != "'") || $0.isSymbol })
            .filter { $0.filter(\.isLetter).count >= 2 }.count
    }

    static func enough(_ text: String, min: Int) -> Bool { words(text) >= min }
}

/// One reason typed to open a lock, kept in `unlock-reasons.json` («أسبابك السابقة»).
struct UnlockReason: Codable, Equatable, Identifiable {
    var id = UUID()
    var date: Date
    var block: String
    var text: String
}

enum ReasonLog {
    static var url: URL { PrayerStore.defaultFolder.appendingPathComponent("unlock-reasons.json") }

    static func load(from u: URL = url) -> [UnlockReason] {
        (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode([UnlockReason].self, from: $0) } ?? []
    }

    static func append(_ r: UnlockReason, to u: URL = url) {
        guard !AppDelegate.snapshotRun else { return }
        var all = load(from: u)
        all.append(r)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: u, options: .atomic)
    }
}

// MARK: - Until the next prayer

enum PrayerUnlock {
    /// The first prayer (not sunrise) after the lock started.
    static func target(after lockedAt: Date, occurrences: [(id: String, date: Date)]) -> (id: String, date: Date)? {
        occurrences.filter { $0.date > lockedAt }.min { $0.date < $1.date }
    }

    /// Opens once that prayer is marked prayed (on time or late) in the prayer log.
    static func satisfied(lockedAt: Date?, occurrences: [(id: String, date: Date)], marks: [String: Bool]) -> Bool {
        guard let at = lockedAt, let t = target(after: at, occurrences: occurrences) else { return false }
        return marks[t.id] == true
    }
}

// MARK: - The phone or a USB stick as a key

/// USB devices connected now, with their serial numbers (IOKit registry, no permission needed).
enum USBKeys {
    struct Device: Hashable, Identifiable {
        var serial: String
        var name: String
        var id: String { serial }
    }

    static func connected() -> [Device] {
        var out: [Device] = []
        for cls in ["IOUSBHostDevice", "IOUSBDevice"] {
            var it: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(cls), &it) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(it) }
            while true {
                let s = IOIteratorNext(it)
                guard s != 0 else { break }
                defer { IOObjectRelease(s) }
                func prop(_ k: String) -> String? {
                    (IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                guard let serial = prop("USB Serial Number") ?? prop("kUSBSerialNumberString"), !serial.isEmpty,
                      !out.contains(where: { $0.serial == serial }) else { continue }
                let name = prop("USB Product Name") ?? prop("kUSBProductString") ?? "USB"
                out.append(Device(serial: serial, name: name))
            }
        }
        return out.sorted { $0.name < $1.name }
    }

    static func isConnected(_ serial: String?) -> Bool {
        guard let serial, !serial.isEmpty else { return false }
        return connected().contains { $0.serial == serial }
    }
}

// MARK: - Locked blocks: the newer locks may only get stricter

extension Tightening {
    static func newerLockOK(_ o: BlockLock, _ n: BlockLock) -> Bool {
        switch o.kind {
        case .math:
            let rank: [MathLevel: Int] = [.easy: 0, .medium: 1, .hard: 2]
            return rank[n.math]! >= rank[o.math]! && n.mathProblems >= o.mathProblems
        case .otherPassword: return n.passwordHash == o.passwordHash
        case .usbKey: return n.usbSerial == o.usbSerial
        case .qrCode: return n.qrToken == o.qrToken
        case .reason: return n.minWords >= o.minWords
        default: return true
        }
    }
}
