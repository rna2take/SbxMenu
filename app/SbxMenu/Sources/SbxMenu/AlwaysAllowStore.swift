import Foundation

// 「常に許可」を選んだ、サンドボックス、プロファイル名、ロールの組み合わせ。
// 以後、同じ組み合わせの頼みは、承認なしで許可する。
// 1 回の許可の時間（minutes）は、記録するときは、設定の defaultGrantMinutes。あとから、組み合わせごとに、画面で変えられる
struct AlwaysAllowEntry: Codable, Equatable {
    let sandbox: String
    let profile: String
    let role: String
    var minutes: Int

    func matches(sandbox: String, profile: String, role: String) -> Bool {
        self.sandbox == sandbox && self.profile == profile && self.role == role
    }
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

    // 同じ組み合わせの記録（あれば）
    static func entry(sandbox: String, profile: String, role: String) -> AlwaysAllowEntry? {
        load().first { $0.matches(sandbox: sandbox, profile: profile, role: role) }
    }

    // 同じ組み合わせが、すでに、あるときは、何もしない（時間も、変えない）
    static func add(sandbox: String, profile: String, role: String, minutes: Int) {
        var entries = load()
        guard !entries.contains(where: { $0.matches(sandbox: sandbox, profile: profile, role: role) }) else { return }
        entries.append(AlwaysAllowEntry(sandbox: sandbox, profile: profile, role: role, minutes: minutes))
        save(entries)
    }

    // 存在しないサンドボックスの記録を消す。消した記録を返す。
    // 名前が同じ、新しいサンドボックスに、前の「常に許可」が、効いてしまわないようにするため
    static func prune(existing: Set<String>) -> [AlwaysAllowEntry] {
        let entries = load()
        let kept = entries.filter { existing.contains($0.sandbox) }
        let removed = entries.filter { !existing.contains($0.sandbox) }
        if !removed.isEmpty { save(kept) }
        return removed
    }

    // 組み合わせの、1 回の許可の時間を、変える
    static func setMinutes(_ minutes: Int, for entry: AlwaysAllowEntry) {
        var entries = load()
        guard let index = entries.firstIndex(where: {
            $0.matches(sandbox: entry.sandbox, profile: entry.profile, role: entry.role)
        }) else { return }
        entries[index].minutes = minutes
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
