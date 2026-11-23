import Foundation

struct IssuedCredentials {
    let accessKeyId: String
    let secretAccessKey: String
    let sessionToken: String
    let expiration: Date
}

// サンドボックスの中の /etc/sandbox-persistent.sh に、AWS の環境変数を、直接書く。
//
// このファイルは、サンドボックスの中で、シェルが起動するたびに読み込まれる（sbx の仕組み）。
// 書いたあとに、Claude が実行する、新しい Bash コマンドから、新しい値が見える
// （このサンドボックスで、動作を確認済み。Mac から sbx exec で書くのは、未確認）。
//
// 他の設定（nvm など）を壊さないよう、目印の間の行だけを、入れ替える。
enum SandboxEnv {
    static let beginMark = "# >>> sbxmenu aws >>>"
    static let endMark = "# <<< sbxmenu aws <<<"

    // block が nil のときは、目印の間を、消すだけ
    static func apply(sandbox: String, block: String?) throws {
        // サンドボックスの中で実行するスクリプト。標準入力から、新しい行を読む。
        // sed -i は、/etc に一時ファイルを作れず失敗するため、一時ファイルを経由して、cat で上書きする
        let script = """
        set -eu
        f=/etc/sandbox-persistent.sh
        tmp=$(mktemp)
        if [ -f "$f" ]; then
          awk '/^\(beginMark)$/{skip=1; next} /^\(endMark)$/{skip=0; next} skip!=1{print}' "$f" > "$tmp"
        fi
        cat >> "$tmp"
        cat "$tmp" > "$f"
        rm -f "$tmp"
        """

        // 鍵は、コマンドの引数に書かず、標準入力で渡す（ps などに、見えないようにするため）
        let command = "sbx exec -i \(Shell.quote(sandbox)) bash -c \(Shell.quote(script))"
        let result = Shell.run(command, input: block ?? "")
        guard result.status == 0 else {
            let reason = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AppError(message: "サンドボックス「\(sandbox)」への書き込みに失敗しました: \(reason)")
        }
    }

    static func exportBlock(_ credentials: IssuedCredentials, region: String?) -> String {
        var lines = [
            beginMark,
            "export AWS_ACCESS_KEY_ID=\(Shell.quote(credentials.accessKeyId))",
            "export AWS_SECRET_ACCESS_KEY=\(Shell.quote(credentials.secretAccessKey))",
            "export AWS_SESSION_TOKEN=\(Shell.quote(credentials.sessionToken))",
        ]
        if let region = region {
            lines.append("export AWS_REGION=\(Shell.quote(region))")
        }
        lines.append(endMark)
        return lines.joined(separator: "\n") + "\n"
    }
}
