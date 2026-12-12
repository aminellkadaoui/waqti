import CryptoKit
import Foundation

/// Item that can be merged between the iPhone and the Mac's copy (tasks, focus sessions).
protocol SyncItem: Identifiable, Codable, Equatable where ID == UUID {
    var updatedAt: Date? { get }
}

extension TaskItem: SyncItem {}
extension FocusSession: SyncItem {}

/// Three-way merge (rules in ios/SYNC.md). `base` holds a fingerprint of each item as it was in the
/// shared folder after the last sync, so we can tell which side really changed it.
/// - Same id on both sides, different content:
///   only the iPhone changed it → iPhone wins; only the Mac changed it → Mac wins;
///   both changed it → the newer wins, using `updatedAt` when present, otherwise the time of the
///   whole file it came from (Mac: the file's modification date; iPhone: its last local change).
/// - Only on the iPhone: new here → kept. It was synced before and is unchanged here → the Mac
///   deleted it → removed. Changed here since → kept.
/// - Only in the Mac's file: new there → added. Synced before (or deleted on the iPhone) → stays deleted.
enum SyncMerge {
    struct Result<T> { var items: [T] }

    static func fingerprint<T: Encodable>(_ item: T) -> String {
        let enc = JSONEncoder(); enc.outputFormatting = .sortedKeys
        guard let d = try? enc.encode(item) else { return "" }
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    /// Fingerprint without `updatedAt`, which the Mac drops when it re-saves a file.
    static func contentFingerprint<T: SyncItem>(_ item: T) -> String {
        guard var obj = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(item))) as? [String: Any] else { return fingerprint(item) }
        obj.removeValue(forKey: "updatedAt")
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: .sortedKeys) else { return "" }
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    static func merge<T: SyncItem>(local: [T], localFileDate: Date,
                                   remote: [T], remoteFileDate: Date,
                                   base: [UUID: String], deletedHere: Set<UUID>) -> Result<T> {
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let localIDs = Set(local.map(\.id))
        var out: [T] = []
        for l in local {
            let lChanged = base[l.id].map { $0 != contentFingerprint(l) } ?? true
            if let r = remoteByID[l.id] {
                let rf = contentFingerprint(r), lf = contentFingerprint(l)
                if rf == lf { out.append(l.updatedAt != nil ? l : r); continue }
                let rChanged = base[r.id].map { $0 != rf } ?? true
                if lChanged && !rChanged { out.append(l); continue }
                if rChanged && !lChanged { out.append(r); continue }
                let lt = l.updatedAt ?? localFileDate
                let rt = r.updatedAt ?? remoteFileDate
                out.append(rt > lt ? r : l)
            } else if base[l.id] != nil && !lChanged {
                continue // deleted on the Mac
            } else {
                out.append(l)
            }
        }
        for r in remote where !localIDs.contains(r.id) {
            if deletedHere.contains(r.id) { continue }
            if let b = base[r.id], b == contentFingerprint(r) { continue } // deleted on the iPhone
            out.append(r)
        }
        return Result(items: out)
    }

    static func base<T: SyncItem>(of items: [T]) -> [UUID: String] {
        Dictionary(items.map { ($0.id, contentFingerprint($0)) }, uniquingKeysWith: { a, _ in a })
    }
}
