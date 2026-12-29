import Foundation

// 記録ファイル（always-allow.json、aws-grants.json、timed-rules.json）の、扱いの共通部分
enum StoreFile {
    // 読めない（壊れた）記録を、次の保存で、空のまま、上書きしてしまわないよう、別名で、残す。
    // 元のファイルは、なくなる（次の保存で、新しく作られる）。別名: <元の名前>.broken-<日時>
    static func setAsideBroken(_ url: URL) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent(url.lastPathComponent + ".broken-" + formatter.string(from: Date()))
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: url, to: backup)
    }

    // ファイルを読んで、JSON から、読む。ファイルが無いときは nil。壊れていたら、別名で残して、nil
    static func load<T: Decodable>(_ type: T.Type, from url: URL, decoder: JSONDecoder = JSONDecoder()) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let value = try? decoder.decode(type, from: data) { return value }
        setAsideBroken(url)
        return nil
    }
}
