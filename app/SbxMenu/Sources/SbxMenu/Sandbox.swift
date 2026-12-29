import Foundation

struct Sandbox {
    let name: String
    let workspace: String?   // Mac 上の作業フォルダ（サンドボックスの中でも、同じパスでマウントされる）
}

enum SandboxLister {
    // 診断用。sbx ls --json の出力を、そのまま返す
    static func rawOutput() -> String {
        let result = Shell.run("sbx ls --json")
        if result.status != 0 {
            return "終了コード \(result.status)\n\(result.error)\n\(result.output)"
        }
        return result.output
    }

    // 配列そのもの、または、配列を値に持つオブジェクトの、どちらでも読めるようにする
    private static func extractItems(_ object: Any) -> [[String: Any]] {
        if let array = object as? [[String: Any]] { return array }
        if let dictionary = object as? [String: Any] {
            for key in dictionary.keys.sorted() {
                if let array = dictionary[key] as? [[String: Any]] { return array }
            }
        }
        return []
    }

    // 1 回の `sbx ls --json` の結果から、一覧（画面用）と、存在する名前（確実に読めたときだけ）を、両方、作る。
    // 画面を開くたびに、sbx ls を 2 回、実行しないため
    struct Snapshot {
        let sandboxes: [Sandbox]
        let existing: Set<String>?
    }

    // sbx ls --json の項目名は、ドキュメントに書かれていない。
    // 「name」と「workspace」を含むキーを探して読む。読めないときは、診断で、生の出力を確認する
    static func snapshot() throws -> Snapshot {
        let result = Shell.run("sbx ls --json")
        guard result.status == 0 else {
            throw AppError(message: "sbx ls に失敗しました: \(result.error.trimmingCharacters(in: .whitespacesAndNewlines))")
        }

        let trimmed = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return Snapshot(sandboxes: [], existing: []) }

        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed])
        } catch {
            throw AppError(message: "sbx ls の出力を JSON として読めません: \(error)")
        }
        if object is NSNull { return Snapshot(sandboxes: [], existing: []) }

        let items = extractItems(object)
        var sandboxes: [Sandbox] = []
        for item in items {
            guard let name = findName(in: item) else { continue }
            sandboxes.append(Sandbox(name: name, workspace: findWorkspace(in: item)))
        }
        return Snapshot(sandboxes: sandboxes, existing: strictNames(trimmed: trimmed, items: items))
    }

    static func list() throws -> [Sandbox] {
        try snapshot().sandboxes
    }

    // 確実に読めたときだけ、名前の集合。空でない出力から、1 件も読めない、読めない項目がある → nil
    private static func strictNames(trimmed: String, items: [[String: Any]]) -> Set<String>? {
        if trimmed == "null" || trimmed == "[]" { return [] }
        guard !items.isEmpty else { return nil }
        var names = Set<String>()
        for item in items {
            guard let name = findName(in: item) else { return nil }
            names.insert(name)
        }
        return names
    }

    // sbx ls --json の項目（配列）。**確実に読めたときだけ**返す（失敗、読めない、読めない項目がある → nil）。
    // 出力の形が、変わったときに、全部を「存在しない」と、誤って判断して、記録を消さないための、用心
    private static func readItems() -> [[String: Any]]? {
        let result = Shell.run("sbx ls --json")
        guard result.status == 0 else { return nil }

        let trimmed = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "null" || trimmed == "[]" { return [] }

        guard
            let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed])
        else { return nil }

        let items = extractItems(object)
        guard !items.isEmpty else { return nil }   // 空でない出力から、1 件も読めない = 読めていない
        for item in items where findName(in: item) == nil { return nil }
        return items
    }

    // 今、存在する、サンドボックスの名前。読めなかったときは nil（呼び出し側は、何も消さない）
    static func existingNames() -> Set<String>? {
        guard let items = readItems() else { return nil }
        return Set(items.compactMap { findName(in: $0) })
    }

    // そのサンドボックスが、確実に、存在しない（一覧が、読めて、載っていない）ときだけ true
    static func isGone(_ name: String) -> Bool {
        guard let names = existingNames() else { return false }
        return !names.contains(name)
    }

    enum State {
        case running     // 動いている
        case notRunning  // 止まっている（status が running 以外）
        case missing     // 存在しない
        case unknown     // 読めなかった
    }

    // サンドボックスの状態。sbx ls --json の "status" を読む（実際の出力で確認した値: "running"、"stopped"）。
    // sbx exec は、止まっているサンドボックスを、起動してしまうため、実行の前に、確認するのに使う
    static func state(of name: String) -> State {
        guard let items = readItems() else { return .unknown }
        guard let item = items.first(where: { findName(in: $0) == name }) else { return .missing }
        for key in item.keys.sorted() where key.lowercased() == "status" {
            if let value = item[key] as? String {
                return value.lowercased() == "running" ? .running : .notRunning
            }
        }
        return .unknown
    }

    private static func findName(in item: [String: Any]) -> String? {
        for key in item.keys.sorted() where key.lowercased() == "name" {
            if let value = stringValue(item[key]) { return value }
        }
        for key in item.keys.sorted() where key.lowercased().contains("name") {
            if let value = stringValue(item[key]) { return value }
        }
        return nil
    }

    private static func findWorkspace(in item: [String: Any]) -> String? {
        for key in item.keys.sorted() where key.lowercased().contains("workspace") {
            if let value = stringValue(item[key]) { return value }
        }
        return nil
    }

    // 文字列、文字列の配列、path を持つオブジェクトのどれでも、先頭の文字列を取り出す
    private static func stringValue(_ value: Any?) -> String? {
        if let text = value as? String, !text.isEmpty { return text }
        if let array = value as? [Any], let first = array.first { return stringValue(first) }
        if let dictionary = value as? [String: Any] {
            return stringValue(dictionary["path"] ?? dictionary["hostPath"] ?? dictionary["host"])
        }
        return nil
    }
}
