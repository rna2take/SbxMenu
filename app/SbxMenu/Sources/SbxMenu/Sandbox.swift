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

    // sbx ls --json の項目名は、ドキュメントに書かれていない。
    // 「name」と「workspace」を含むキーを探して読む。読めないときは、診断で、生の出力を確認する
    static func list() throws -> [Sandbox] {
        let result = Shell.run("sbx ls --json")
        guard result.status == 0 else {
            throw AppError(message: "sbx ls に失敗しました: \(result.error.trimmingCharacters(in: .whitespacesAndNewlines))")
        }

        let trimmed = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }

        let object: Any
        do {
            object = try JSONSerialization.jsonObject(
                with: Data(trimmed.utf8),
                options: [.fragmentsAllowed]
            )
        } catch {
            throw AppError(message: "sbx ls の出力を JSON として読めません: \(error)")
        }
        if object is NSNull { return [] }

        // 配列そのもの、または、配列を値に持つオブジェクトの、どちらでも読めるようにする
        var items: [[String: Any]] = []
        if let array = object as? [[String: Any]] {
            items = array
        } else if let dictionary = object as? [String: Any] {
            for key in dictionary.keys.sorted() {
                if let array = dictionary[key] as? [[String: Any]] {
                    items = array
                    break
                }
            }
        }

        var sandboxes: [Sandbox] = []
        for item in items {
            guard let name = findName(in: item) else { continue }
            sandboxes.append(Sandbox(name: name, workspace: findWorkspace(in: item)))
        }
        return sandboxes
    }

    // 今、存在する、サンドボックスの名前。**確実に読めたときだけ**返す。
    // sbx ls が失敗した、出力が読めない、名前が取れない項目がある、のいずれかなら、nil（呼び出し側は、何も消さない）。
    // 出力の形が、変わったときに、全部を「存在しない」と、誤って判断して、記録を消さないための、用心
    static func existingNames() -> Set<String>? {
        let result = Shell.run("sbx ls --json")
        guard result.status == 0 else { return nil }

        let trimmed = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "null" || trimmed == "[]" { return [] }

        guard
            let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed])
        else { return nil }

        var items: [[String: Any]] = []
        if let array = object as? [[String: Any]] {
            items = array
        } else if let dictionary = object as? [String: Any] {
            for key in dictionary.keys.sorted() {
                if let array = dictionary[key] as? [[String: Any]] {
                    items = array
                    break
                }
            }
        }
        guard !items.isEmpty else { return nil }   // 空でない出力から、1 件も読めない = 読めていない

        var names = Set<String>()
        for item in items {
            guard let name = findName(in: item) else { return nil }
            names.insert(name)
        }
        return names
    }

    // そのサンドボックスが、確実に、存在しない（一覧が、読めて、載っていない）ときだけ true
    static func isGone(_ name: String) -> Bool {
        guard let names = existingNames() else { return false }
        return !names.contains(name)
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
