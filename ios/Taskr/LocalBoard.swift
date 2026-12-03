import Foundation

/// Last signed-in account and the last Today / Everything lists. Used when the network fails.
enum LocalBoard {
    struct Snap: Codable {
        var savedAt: Date
        var tasks: [TaskItem]
        var occurrences: [TaskOccurrence]
        var tomorrowTasks: [TaskItem]
        var tomorrowOccurrences: [TaskOccurrence]
        var finished: [TaskItem]
        var buckets: [Bucket]
    }

    private static let staleAfter: TimeInterval = 5 * 60

    static func saveAccount(_ account: UserAccount) {
        write(AccountFile(account: account, savedAt: Date()), name: "account.json")
    }

    static func loadAccount() -> UserAccount? {
        load(AccountFile.self, name: "account.json")?.account
    }

    static func saveSnap(_ snap: Snap, view: String) {
        write(snap, name: "board-\(view).json")
    }

    static func loadSnap(view: String) -> Snap? {
        load(Snap.self, name: "board-\(view).json")
    }

    static func isStale(_ savedAt: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(savedAt) > staleAfter
    }

    static func clearBoards() {
        for name in ["board-today.json", "board-all.json"] {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    static func clear() {
        clearBoards()
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("account.json"))
    }

    private struct AccountFile: Codable {
        var account: UserAccount
        var savedAt: Date
    }

    private static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("TaskrLocal", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func write<T: Encodable>(_ value: T, name: String) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(value) else { return }
        try? data.write(to: dir.appendingPathComponent(name), options: .atomic)
    }

    private static func load<T: Decodable>(_ type: T.Type, name: String) -> T? {
        let url = dir.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(type, from: data)
    }
}
