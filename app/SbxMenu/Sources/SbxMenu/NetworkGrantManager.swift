import Foundation

// サンドボックスごとの、通信の許可（sbx のネットワークの許可ルール）を、足す。
// 時間つきの許可は、足したルールの ID を、記録して、時間が過ぎたら、ルールを消す。
// （sbx には、期限つきの許可が、ないため。アプリが、足して、消す）
//
// 期限の処理は、定期的に調べずに、いちばん早い期限の時刻に、1 回だけ動くタイマーで行う。
// Mac が、スリープから起きたときと、アプリの起動時にも、すぐに、確認する。
final class NetworkGrantManager {
    struct TimedRule: Codable {
        let sandbox: String
        let ruleId: String
        let resource: String        // 表示用（許可した宛先）
        let expiresAt: Date
    }

    // 状態は、メインスレッドだけで読み書きする
    private(set) var rules: [TimedRule] = []
    private var timer: Timer?
    private var removing: Set<String> = []     // 取り消しの処理中のルール（二重に、始めないため）

    var onError: ((String, Error) -> Void)?

    private static var storeURL: URL {
        Config.directory.appendingPathComponent("timed-rules.json")
    }

    init() {
        if let loaded = StoreFile.load([TimedRule].self, from: NetworkGrantManager.storeURL) {
            rules = loaded
        }
    }

    func start() {
        removeExpired()
    }

    // Mac が、スリープから、起きたとき（AppDelegate が呼ぶ）。スリープの間に過ぎた期限を、すぐに処理する
    func handleWake() {
        removeExpired()
    }

    private static func key(_ rule: TimedRule) -> String { rule.sandbox + "\u{1F}" + rule.ruleId }

    // いちばん早い期限の時刻に、1 回だけ動くタイマーを、仕掛け直す。
    // すでに過ぎていて、消せていない（失敗した、など）ものがあるときは、30 秒後に、再試行する
    private func scheduleNext() {
        timer?.invalidate()
        timer = nil
        let waiting = rules.filter { !removing.contains(NetworkGrantManager.key($0)) }
        guard let next = waiting.map({ $0.expiresAt }).min() else { return }
        let fire = next > Date() ? next : Date().addingTimeInterval(30)
        let newTimer = Timer(fire: fire, interval: 0, repeats: false) { [weak self] _ in
            self?.removeExpired()
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Config.directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(rules) else { return }
        try? data.write(to: NetworkGrantManager.storeURL, options: .atomic)
    }

    // MARK: - 許可

    // minutes が nil のときは、ずっと許可する（ルールは、残る）
    func grant(
        sandbox: String,
        targets: [NetworkTarget],
        minutes: Int?,
        completion: @escaping (String?, Error?) -> Void
    ) {
        DispatchQueue.global().async {
            do {
                let result = try NetworkGrantManager.apply(sandbox: sandbox, targets: targets, minutes: minutes)
                DispatchQueue.main.async {
                    self.rules.append(contentsOf: result.newRules)
                    self.save()
                    self.scheduleNext()
                    completion(result.message, nil)
                }
            } catch {
                DispatchQueue.main.async {
                    // 巻き戻しで、消せなかったルールが、残っているときは、期限切れとして、記録する（消すまで、再試行する）
                    if let failure = error as? ApplyFailure, !failure.leftover.isEmpty {
                        self.rules.append(contentsOf: failure.leftover)
                        self.save()
                        self.scheduleNext()
                    }
                    completion(nil, error)
                }
            }
        }
    }

    // 途中で失敗した（巻き戻したあと）。巻き戻しで消せなかったルールは、leftover に入る
    struct ApplyFailure: LocalizedError, CustomStringConvertible {
        let message: String
        let leftover: [TimedRule]
        var errorDescription: String? { message }
        var description: String { message }
    }

    struct ApplyResult {
        let message: String
        let newRules: [TimedRule]
    }

    static func apply(sandbox: String, targets: [NetworkTarget], minutes: Int?) throws -> ApplyResult {
        // 同じサンドボックスへの許可は、1 つずつ行う（許可の前後で、ルールの ID を比べるため、
        // 同時に走ると、お互いのルールを、自分のものと取り違えてしまう）
        let sandboxLock = NamedLocks.lock(for: "network:" + sandbox)
        sandboxLock.lock()
        defer { sandboxLock.unlock() }

        let before = try ruleIds(sandbox: sandbox)

        // 承認待ちが、すでにあるものは、その承認待ちに、答える（承認待ちが、一覧から消える）
        let pending = (try? fetchPending()) ?? []
        for target in targets {
            let command: String
            if target.hasHttpScope {
                // パスやメソッドを指定したときは、承認待ちには、答えずに、範囲つきのルールを足す。
                // sbx は、パスを指定するときに、メソッドも、指定する必要がある（なければ ANY）
                let method = target.method ?? "ANY"
                let path = target.path ?? "/**"
                command = "sbx policy allow network --sandbox \(Shell.quote(sandbox)) \(Shell.quote(target.host)) --method \(Shell.quote(method)) --path \(Shell.quote(path))"
            } else if let approval = pending.first(where: { $0.sandboxName == sandbox && $0.title == target.host }) {
                command = "sbx policy approval respond \(Shell.quote(approval.id)) --option allow"
            } else {
                command = "sbx policy allow network --sandbox \(Shell.quote(sandbox)) \(Shell.quote(target.host))"
            }
            let result = Shell.run(command)
            guard result.status == 0 else {
                let reason = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
                // すでに足したルールを、残さない（全部成功か、全部なしにする）
                let outcome = rollback(sandbox: sandbox, before: before)
                var message = "「\(target.label)」の許可に失敗しました: \(reason)"
                if !outcome.verified {
                    message += "\n足したルールを、取り消せたかを、確認できませんでした。Mac のターミナルで「sbx policy ls \(sandbox)」を実行して、残っているルールがないかを、確認してください"
                }
                throw ApplyFailure(message: message, leftover: outcome.leftover)
            }
        }

        let hostList = targets.map { $0.label }.joined(separator: "、")
        guard let minutes = minutes else {
            return ApplyResult(
                message: "許可しました: \(hostList)（ずっと）。もう一度、実行してください。",
                newRules: []
            )
        }

        // 新しくできたルールの ID を、見つける（許可の前後で、ルールの ID の一覧を、比べる）
        Thread.sleep(forTimeInterval: 1)
        let after = try ruleIds(sandbox: sandbox)
        let newIds = after.subtracting(before)
        let expiresAt = Date().addingTimeInterval(Double(minutes) * 60)
        let newRules = newIds.sorted().map {
            TimedRule(sandbox: sandbox, ruleId: $0, resource: hostList, expiresAt: expiresAt)
        }

        if newRules.isEmpty {
            return ApplyResult(
                message: "許可しました: \(hostList)。ただし、時間つきの許可を、記録できませんでした（新しいルールの ID を、見つけられませんでした）。許可は、ずっと続きます。もう一度、実行してください。",
                newRules: []
            )
        }
        return ApplyResult(
            message: "許可しました: \(hostList)（\(Config.label(minutes: minutes))。時間が過ぎたら、許可を取り消します）。もう一度、実行してください。",
            newRules: newRules
        )
    }

    // 途中で失敗したとき、この呼び出しで足したルール（前後の一覧の差）を、取り消す。
    // 取り消せなかったものは、あとで、再試行できるように、期限切れの記録として、返す
    // verified は、ルールの一覧を読めて、取り消しを、確認できたとき（一覧を、3 回まで、試す）
    private static func rollback(sandbox: String, before: Set<String>) -> (leftover: [TimedRule], verified: Bool) {
        var listed: Set<String>?
        for attempt in 0..<3 {
            if let ids = try? ruleIds(sandbox: sandbox) { listed = ids; break }
            if attempt < 2 { Thread.sleep(forTimeInterval: 0.5) }
        }
        guard let after = listed else { return ([], false) }
        var leftover: [TimedRule] = []
        for id in after.subtracting(before).sorted() {
            let result = Shell.run("sbx policy rm network --force --sandbox \(Shell.quote(sandbox)) --id \(Shell.quote(id))")
            let reason = result.error.lowercased()
            if result.status != 0 && !reason.contains("not found") {
                leftover.append(TimedRule(sandbox: sandbox, ruleId: id, resource: "（許可の途中の失敗で、巻き戻せなかったもの）", expiresAt: Date()))
            }
        }
        return (leftover, true)
    }

    // そのサンドボックスに適用されているルールの ID の一覧（sbx policy ls <名前> -q）
    private static func ruleIds(sandbox: String) throws -> Set<String> {
        let result = Shell.run("sbx policy ls \(Shell.quote(sandbox)) -q")
        guard result.status == 0 else {
            let reason = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AppError(message: "ルールの一覧を取れませんでした: \(reason)")
        }
        let ids = result.output
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return Set(ids)
    }

    private static func fetchPending() throws -> [Approval] {
        let result = Shell.run("sbx policy approval ls --json")
        guard result.status == 0 else { return [] }
        return try Approval.parseList(result.output)
    }

    // MARK: - 時間が過ぎた許可の取り消し

    private func removeExpired() {
        let now = Date()
        for rule in rules where rule.expiresAt <= now && !removing.contains(NetworkGrantManager.key(rule)) {
            let key = NetworkGrantManager.key(rule)
            removing.insert(key)
            DispatchQueue.global().async {
                let command = "sbx policy rm network --force --sandbox \(Shell.quote(rule.sandbox)) --id \(Shell.quote(rule.ruleId))"
                let result = Shell.run(command)
                let reason = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
                // ルールが、すでに無い場合（手で消した場合など）も、記録からは外す
                let alreadyGone = reason.lowercased().contains("not found")
                // サンドボックスごと、無くなっているときも、記録から外す（ルールは、サンドボックスと、一緒に、無くなる）
                let sandboxGone = (result.status != 0 && !alreadyGone) ? SandboxLister.isGone(rule.sandbox) : false

                DispatchQueue.main.async {
                    self.removing.remove(key)
                    if result.status == 0 || alreadyGone || sandboxGone {
                        self.rules.removeAll { $0.ruleId == rule.ruleId && $0.sandbox == rule.sandbox }
                        self.save()
                    } else {
                        self.onError?(rule.sandbox, AppError(message: "許可の取り消しに失敗しました（\(rule.resource)）: \(reason)"))
                    }
                    self.scheduleNext()   // 失敗したものが残っていれば、30 秒後に、再試行する
                }
            }
        }
        scheduleNext()
    }
}
