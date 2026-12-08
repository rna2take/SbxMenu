import Foundation

// 「常に許可」を選んだ、サンドボックス、プロファイル名、ロールの組み合わせ。
// 以後、同じ組み合わせの頼みは、承認なしで許可する（付与の時間は、設定の defaultGrantMinutes）。
// プロファイル名が、ないもの（プロファイル方式になる前の記録）は、どの頼みとも、一致しない
struct AlwaysAllowEntry: Codable, Equatable {
    let sandbox: String
    let profile: String?
    let role: String
}

enum AlwaysAllowStore {
    static var url: URL {
        Config.directory.appendingPathComponent("always-allow.json")
    }

    static func load() -> [AlwaysAllowEntry] {
        guard
            let data = try? Data(contentsOf: url),
            let entries = try? JSONDecoder().decode([AlwaysAllowEntry].self, from: data)
        else { return [] }
        return entries
    }

    static func contains(sandbox: String, profile: String, role: String) -> Bool {
        load().contains(AlwaysAllowEntry(sandbox: sandbox, profile: profile, role: role))
    }

    static func add(sandbox: String, profile: String, role: String) {
        var entries = load()
        let entry = AlwaysAllowEntry(sandbox: sandbox, profile: profile, role: role)
        guard !entries.contains(entry) else { return }
        entries.append(entry)
        save(entries)
    }

    static func remove(_ entry: AlwaysAllowEntry) {
        save(load().filter { $0 != entry })
    }

    private static func save(_ entries: [AlwaysAllowEntry]) {
        try? FileManager.default.createDirectory(at: Config.directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
