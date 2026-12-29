import Foundation

struct IssuedCredentials {
    let accessKeyId: String
    let secretAccessKey: String
    let sessionToken: String
    let expiration: Date
}

// サンドボックスの中に、AWS の鍵を、プロファイルとして書く（credential_process 方式）。
//
//   ~/.aws/sbxmenu/<プロファイル名>.json  鍵（AWS が決めた形式の JSON。更新のたびに上書き）
//   ~/.aws/config                         [profile <名前>] に、credential_process = cat <上の JSON> と書く
//
// AWS CLI と SDK は、鍵が要るときに、credential_process のコマンドを実行して、鍵を読む。
// 期限が近づくと、もう一度、読み直す。環境変数には、鍵を出さない。
// ~ は、sbx exec を実行したユーザーのホーム（サンドボックスでは、通常 /home/agent）。
//
// 他の設定を壊さないよう、プロファイルごとの目印の間の行だけを、入れ替える。
enum SandboxEnv {
    // MARK: - プロファイル（credential_process）

    // プロファイル名の、確認（英数字と - _ だけ、32 文字まで）。default も、明示されれば、使える
    static func isValidProfileName(_ name: String) -> Bool {
        name.range(of: "^[A-Za-z0-9_-]{1,32}\\z", options: .regularExpression) != nil
    }

    private static func sectionHeader(_ profile: String) -> String {
        profile == "default" ? "[default]" : "[profile \(profile)]"
    }

    private static func profileBegin(_ profile: String) -> String { "# >>> sbxmenu profile \(profile) >>>" }
    private static func profileEnd(_ profile: String) -> String { "# <<< sbxmenu profile \(profile) <<<" }

    // 設定ファイルから、このアプリが書いたブロック（始まりの目印から、終わりの目印まで）を、取り除く awk。
    // 終わりの目印が、見つからないときは、何も取り除かない（ユーザーの設定を、巻き込んで消さないため）
    private static func stripBlockAwk(_ profile: String) -> String {
        let begin = profileBegin(profile)
        let end = profileEnd(profile)
        return "awk -v b='\(begin)' -v e='\(end)' '$0==b{buf=$0; inb=1; next} inb{buf=buf \"\\n\" $0; if($0==e){inb=0; buf=\"\"} next} {print} END{if(inb) print buf}'"
    }

    // 鍵の JSON（AWS の credential_process の形式）
    static func credentialJSON(_ credentials: IssuedCredentials) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        let object: [String: Any] = [
            "Version": 1,
            "AccessKeyId": credentials.accessKeyId,
            "SecretAccessKey": credentials.secretAccessKey,
            "SessionToken": credentials.sessionToken,
            "Expiration": formatter.string(from: credentials.expiration),
        ]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? ""
    }

    // サンドボックスの中で実行する、プロファイルを書くスクリプト。鍵の JSON は、標準入力で受け取る
    static func writeScript(profile: String, region: String?) -> String {
        // リージョンは、設定ファイル（config.json）の値。あるときだけ、プロファイルに書く
        let regionCommand = region.map { "echo \(Shell.quote("region = " + $0))" } ?? ":"
        return """
        set -eu
        d="$HOME/.aws"
        mkdir -p "$d/sbxmenu"
        chmod 700 "$d/sbxmenu"
        json="$d/sbxmenu/\(profile).json"
        umask 077
        cat > "$json.tmp"
        mv "$json.tmp" "$json"
        cfg="$d/config"
        tmp=$(mktemp)
        if [ -f "$cfg" ]; then
          \(stripBlockAwk(profile)) "$cfg" > "$tmp"
        fi
        if grep -qxF '\(sectionHeader(profile))' "$tmp"; then
          echo "~/.aws/config に、同じ名前のプロファイルが、すでにあります（このアプリが書いたものではありません）: \(profile)" >&2
          rm -f "$tmp" "$json"
          exit 3
        fi
        {
          echo '\(profileBegin(profile))'
          echo '\(sectionHeader(profile))'
          echo "credential_process = cat $json"
          \(regionCommand)
          echo '\(profileEnd(profile))'
        } >> "$tmp"
        cat "$tmp" > "$cfg"
        rm -f "$tmp"
        """
    }

    // サンドボックスの中で実行する、プロファイルを消すスクリプト
    static func removeScript(profile: String) -> String {
        """
        set -eu
        d="$HOME/.aws"
        rm -f "$d/sbxmenu/\(profile).json" "$d/sbxmenu/\(profile).json.tmp"
        cfg="$d/config"
        if [ -f "$cfg" ]; then
          tmp=$(mktemp)
          \(stripBlockAwk(profile)) "$cfg" > "$tmp"
          cat "$tmp" > "$cfg"
          rm -f "$tmp"
        fi
        """
    }

    // プロファイルを書く（付与と、更新の両方で使う）。鍵の JSON は、標準入力で渡す
    static func writeProfile(sandbox: String, profile: String, credentials: IssuedCredentials, region: String?) throws {
        guard isValidProfileName(profile) else {
            throw AppError(message: "プロファイル名が正しくありません: \(profile)")
        }
        let script = writeScript(profile: profile, region: region)
        let command = "sbx exec -i \(Shell.quote(sandbox)) bash -c \(Shell.quote(script))"
        let result = Shell.run(command, input: credentialJSON(credentials))
        guard result.status == 0 else {
            let reason = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AppError(message: "サンドボックス「\(sandbox)」への書き込みに失敗しました: \(reason)")
        }
    }

    // プロファイルを消す（付与の終わりと、停止のとき）
    static func removeProfile(sandbox: String, profile: String) throws {
        guard isValidProfileName(profile) else { return }
        let script = removeScript(profile: profile)
        let result = Shell.run("sbx exec \(Shell.quote(sandbox)) bash -c \(Shell.quote(script))")
        guard result.status == 0 else {
            let reason = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AppError(message: "サンドボックス「\(sandbox)」のプロファイル「\(profile)」を消せませんでした: \(reason)")
        }
    }
}
