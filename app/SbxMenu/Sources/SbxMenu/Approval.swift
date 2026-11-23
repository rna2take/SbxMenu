import Foundation

// sbx policy approval ls --json の 1 件
// JSON の項目: id / sandbox_name / title / detail / options / created_at
struct Approval {
    let id: String
    let sandboxName: String
    let title: String      // 接続先。HTTP ルールがあるホストでは「GET example.org:443/other」のように、メソッドとパスが入る
    let detail: String

    // ダイアログに出す文章
    var message: String {
        let detailOneLine = detail.replacingOccurrences(of: "\n", with: " / ")
        return "サンドボックス: \(sandboxName)\n接続先: \(title)\n\(detailOneLine)"
    }

    // 一覧の JSON を読む。承認待ちが 0 件のとき（空の出力、または [] ）は、空の配列を返す
    static func parseList(_ jsonText: String) throws -> [Approval] {
        let trimmed = jsonText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }

        let object: Any
        do {
            object = try JSONSerialization.jsonObject(
                with: Data(trimmed.utf8),
                options: [.fragmentsAllowed]
            )
        } catch {
            throw AppError(message: "承認待ちの一覧を JSON として読めません: \(error)")
        }

        // 承認待ちが 0 件のとき、null を返す場合にも備える
        if object is NSNull { return [] }
        guard let items = object as? [[String: Any]] else {
            throw AppError(message: "承認待ちの一覧の形式が想定と違います")
        }

        var approvals: [Approval] = []
        for item in items {
            guard let id = item["id"] as? String else { continue }
            approvals.append(Approval(
                id: id,
                sandboxName: item["sandbox_name"] as? String ?? "(不明)",
                title: item["title"] as? String ?? "(不明)",
                detail: item["detail"] as? String ?? ""
            ))
        }
        return approvals
    }
}

struct AppError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
