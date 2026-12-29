import Foundation

// サンドボックスと、プロファイル名ごとに、指定したロールの一時的な鍵を発行して、
// サンドボックスの中の、AWS のプロファイル（credential_process）として書く。
// 付与の時間のあいだは、鍵の期限の前に、自動で作り直す。付与の時間が過ぎたら、プロファイルを消す。
// 1 つのサンドボックスに、名前の違うプロファイルを、複数、同時に付けられる。
//
// 期限の処理は、定期的に調べずに、次に何かが起きる時刻（付与の終わり、鍵の更新の時刻）に、1 回だけ動くタイマーで行う。
// Mac が、スリープから起きたときも、すぐに、確認する（スリープの間に、過ぎた期限を、取りこぼさないため）。
//
// 付与の記録（サンドボックス、プロファイル、ロール、付与の終わり、鍵の期限。鍵の値は、含まない）は、
// ファイル（aws-grants.json）に保存する。アプリが、終了、または、落ちても、記録が残る。
//   - 起動時: まだ有効な付与は、再開する。付与の終わりを過ぎたものは、「片づけ待ち」にする
//   - 片づけ待ちは、そのサンドボックスから、MCP の呼び出しが来たとき（= 動いている）に、プロファイルを消す。
//     止まっているサンドボックスを、起動してしまわないため、アプリの側からは、消しに行かない
final class GrantManager {
    struct Grant: Codable {
        let sandbox: String
        let profile: String         // サンドボックスの中の、AWS のプロファイル名（Claude が指定する）
        let role: RoleConfig
        let grantUntil: Date        // 付与の時間（ユーザーが選んだ時間）の終わり
        var keyExpiration: Date     // 今の鍵（AWS の一時的な鍵）の期限
    }

    // 状態は、メインスレッドだけで読み書きする
    private(set) var grants: [String: Grant] = [:]   // キーは、サンドボックスとプロファイルの組

    private static func key(_ sandbox: String, _ profile: String) -> String { sandbox + "\u{1F}" + profile }

    // そのサンドボックスで、付与中のもの
    func grants(for sandbox: String) -> [Grant] {
        grants.values.filter { $0.sandbox == sandbox }.sorted { $0.profile < $1.profile }
    }
    private var timer: Timer?
    private var renewing: Set<String> = []          // 更新の処理中のもの（二重に、始めないため）

    private(set) var waiting: Set<String> = []           // サンドボックスが止まっていて、更新できないもの（動いたときに、再開する）
    private(set) var pendingCleanup: [Grant] = []        // 片づけ待ち（付与の終わりを過ぎた、または、消せなかったもの）
    private var cleaning: Set<String> = []          // 片づけの処理中のもの

    var onError: ((String, Error) -> Void)?

    private static var storeURL: URL {
        Config.directory.appendingPathComponent("aws-grants.json")
    }

    // MARK: - 記録の保存と読み込み（鍵の値は、保存しない）

    private func save() {
        try? FileManager.default.createDirectory(at: Config.directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let all = Array(grants.values) + pendingCleanup
        guard let data = try? encoder.encode(all) else { return }
        try? data.write(to: GrantManager.storeURL, options: .atomic)
    }

    // 起動時に、記録を読む。まだ有効なものは、再開し、付与の終わりを過ぎたものは、片づけ待ちにする
    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let loaded = StoreFile.load([Grant].self, from: GrantManager.storeURL, decoder: decoder) else { return }
        let now = Date()
        for grant in loaded {
            if grant.grantUntil > now {
                grants[GrantManager.key(grant.sandbox, grant.profile)] = grant
            } else {
                pendingCleanup.append(grant)
            }
        }
    }

    func start() {
        load()
        dropRecordsOfMissingSandboxes()
        tick()
    }

    // Mac が、スリープから、起きたとき（AppDelegate が呼ぶ）。スリープの間に過ぎた期限を、すぐに処理する
    func handleWake() {
        tick()
    }

    // 次に、何かが起きる時刻（付与の終わり、または、鍵の更新を始める時刻）の、いちばん早いもの
    private func nextEventDate() -> Date? {
        var dates: [Date] = []
        for grant in grants.values {
            let key = GrantManager.key(grant.sandbox, grant.profile)
            if renewing.contains(key) || waiting.contains(key) { continue }
            dates.append(grant.grantUntil)
            dates.append(grant.keyExpiration.addingTimeInterval(-GrantManager.renewMargin(grant)))
        }
        return dates.min()
    }

    // 鍵の更新を始める余裕（鍵の期限の、何秒前か）
    static func renewMargin(_ grant: Grant) -> TimeInterval {
        let keySeconds = grant.role.durationSeconds ?? 3600
        return Double(max(120, min(600, keySeconds / 3)))
    }

    // 次の時刻に、1 回だけ動くタイマーを、仕掛け直す。すでに過ぎている（更新に失敗した、など）ときは、30 秒後に、再試行する
    private func scheduleNext() {
        timer?.invalidate()
        timer = nil
        guard let next = nextEventDate() else { return }
        let fire = next > Date() ? next : Date().addingTimeInterval(30)
        let newTimer = Timer(fire: fire, interval: 0, repeats: false) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    // MARK: - 付与・変更・停止

    // 付与する。同じプロファイル名が、すでに付与中なら、ロールの変更になる（別のロールの鍵に書き換える）
    func grant(
        sandbox: String,
        profile: String,
        role: RoleConfig,
        minutes: Int,
        config: Config,
        completion: @escaping (Error?) -> Void
    ) {
        let until = Date().addingTimeInterval(Double(minutes) * 60)
        let key = GrantManager.key(sandbox, profile)
        DispatchQueue.global().async {
            do {
                // sbx exec は、止まっているサンドボックスを、起動してしまう。動いているときだけ、付与する
                // （鍵を発行する前に、確認する）
                switch SandboxLister.state(of: sandbox) {
                case .running:
                    break
                case .notRunning:
                    throw AppError(message: "サンドボックス「\(sandbox)」は、止まっています。先に、起動してください（アプリは、止まっているサンドボックスを、勝手に起動しません）")
                case .missing:
                    throw AppError(message: "サンドボックス「\(sandbox)」は、存在しません")
                case .unknown:
                    throw AppError(message: "サンドボックス「\(sandbox)」の状態を、確認できませんでした（sbx ls が読めません）。しばらくして、もう一度、試してください")
                }
                let credentials = try GrantManager.issue(
                    role: role, sandbox: sandbox, config: config, remainingSeconds: until.timeIntervalSinceNow
                )
                // 同じプロファイルへの、書き込みと削除は、1 つずつ行う（更新と、ロールの変更、停止が、重ならないように）。
                // 記録の更新も、ロックを持ったまま、メインキューに予約する（あとから来る更新の確認より、先に処理される）
                let lock = NamedLocks.lock(for: key)
                lock.lock()
                defer { lock.unlock() }
                try SandboxEnv.writeProfile(
                    sandbox: sandbox, profile: profile, credentials: credentials, region: config.awsRegion
                )
                DispatchQueue.main.async {
                    self.grants[key] = Grant(
                        sandbox: sandbox, profile: profile, role: role,
                        grantUntil: until, keyExpiration: credentials.expiration
                    )
                    // 同じ組み合わせの、古い「片づけ待ち」は、新しい付与で、置き換わる（新しいプロファイルを、消さないため）
                    self.pendingCleanup.removeAll { $0.sandbox == sandbox && $0.profile == profile }
                    self.waiting.remove(key)
                    self.save()
                    self.scheduleNext()
                    completion(nil)
                }
            } catch {
                DispatchQueue.main.async { completion(error) }
            }
        }
    }

    // 停止する。プロファイルを消して、更新をやめる。
    // すでに発行した鍵は、期限まで使える（取り消せない）
    func stop(sandbox: String, profile: String, completion: ((Error?) -> Void)? = nil) {
        let record = grants.removeValue(forKey: GrantManager.key(sandbox, profile))
        save()
        scheduleNext()
        DispatchQueue.global().async {
            // sbx exec は、止まっているサンドボックスを、起動してしまう。動いているときだけ、実行する
            switch SandboxLister.state(of: sandbox) {
            case .running:
                break
            case .missing:
                DispatchQueue.main.async { completion?(nil) }   // サンドボックスが無い: 消すものが無い
                return
            case .notRunning, .unknown:
                // 動いていない（または、読めない）: 起動せずに、「片づけ待ち」にする。動いたときに、消す。
                // 読めなかったときは、あとで、もう一度、確かめる
                let unknown = SandboxLister.state(of: sandbox) == .unknown
                DispatchQueue.main.async {
                    if let record = record {
                        self.pendingCleanup.append(record)
                        self.save()
                        if unknown { self.scheduleCleanupRetry() }
                    }
                    completion?(nil)
                }
                return
            }
            do {
                let lock = NamedLocks.lock(for: GrantManager.key(sandbox, profile))
                lock.lock()
                defer { lock.unlock() }
                try SandboxEnv.removeProfile(sandbox: sandbox, profile: profile)
                DispatchQueue.main.async { completion?(nil) }
            } catch {
                // サンドボックスが、すでに、無いときは、消すものが、無いので、成功として扱う
                let gone = SandboxLister.isGone(sandbox)
                DispatchQueue.main.async {
                    // 消せなかったときは、「片づけ待ち」に、残す（そのサンドボックスから、MCP の呼び出しが来たときに、再び、消す）
                    if !gone, let record = record {
                        self.pendingCleanup.append(record)
                        self.save()
                        self.scheduleCleanupRetry()
                    }
                    completion?(gone ? nil : error)
                }
            }
        }
    }

    // MARK: - 片づけ待ち（付与の終わりを過ぎて、まだ、プロファイルを消せていないもの）

    // 存在しないサンドボックスの記録を、捨てる（確実に読めたときだけ）。起動時に、バックグラウンドで行う
    private func dropRecordsOfMissingSandboxes() {
        DispatchQueue.global().async {
            guard let existing = SandboxLister.existingNames() else { return }
            DispatchQueue.main.async {
                let before = self.grants.count + self.pendingCleanup.count
                self.grants = self.grants.filter { existing.contains($0.value.sandbox) }
                self.pendingCleanup.removeAll { !existing.contains($0.sandbox) }
                if self.grants.count + self.pendingCleanup.count != before {
                    self.save()
                    self.scheduleNext()
                }
            }
        }
    }

    // 状態を読めなかった、または、消せなかったときだけ、30 秒後に、もう一度、片づけを試す
    // （MCP の呼び出しが来るまで、待ち続けないため。定期的な確認ではなく、失敗したときの、再試行）
    private var cleanupRetryScheduled = false

    private func scheduleCleanupRetry() {
        guard !cleanupRetryScheduled else { return }
        cleanupRetryScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            self.cleanupRetryScheduled = false
            self.retryPendingCleanups()
        }
    }

    func retryPendingCleanups() {
        for sandbox in Set(pendingCleanup.map { $0.sandbox }) {
            DispatchQueue.global().async {
                let state = SandboxLister.state(of: sandbox)
                DispatchQueue.main.async {
                    switch state {
                    case .running: self.cleanupPending(for: sandbox)
                    case .unknown: self.scheduleCleanupRetry()
                    case .missing:
                        self.pendingCleanup.removeAll { $0.sandbox == sandbox }
                        self.save()
                    case .notRunning: break   // 動いたときに、MCP の呼び出しで、片づける
                    }
                }
            }
        }
    }

    // そのサンドボックスから、MCP の呼び出しが来た（= 動いている）。
    // 止まっていて、待っていた更新を、再開し、片づけ待ちの、プロファイルを、消す
    func sandboxBecameActive(_ sandbox: String) {
        let resumed = waiting.filter { $0.hasPrefix(sandbox + "\u{1F}") }
        if !resumed.isEmpty {
            waiting.subtract(resumed)
            tick()
        }
        cleanupPending(for: sandbox)
    }

    private func cleanupPending(for sandbox: String) {
        let items = pendingCleanup.filter { $0.sandbox == sandbox }
        guard !items.isEmpty else { return }
        for record in items {
            let key = GrantManager.key(record.sandbox, record.profile)
            if cleaning.contains(key) { continue }
            // 同じ組み合わせの、新しい付与が、今、有効なら、消さない（新しいプロファイルを、消してしまうため）
            if grants[key] != nil {
                pendingCleanup.removeAll { $0.sandbox == record.sandbox && $0.profile == record.profile }
                save()
                continue
            }
            cleaning.insert(key)
            DispatchQueue.global().async {
                let succeeded: Bool
                do {
                    let lock = NamedLocks.lock(for: key)
                    lock.lock()
                    defer { lock.unlock() }
                    try SandboxEnv.removeProfile(sandbox: record.sandbox, profile: record.profile)
                    succeeded = true
                } catch {
                    succeeded = SandboxLister.isGone(record.sandbox)
                }
                DispatchQueue.main.async {
                    self.cleaning.remove(key)
                    if succeeded {
                        self.pendingCleanup.removeAll { $0.sandbox == record.sandbox && $0.profile == record.profile }
                        self.save()
                    }
                }
            }
        }
    }

    // MARK: - 自動更新と、付与の終了

    private func tick() {
        let now = Date()
        for (_, grant) in grants {
            let key = GrantManager.key(grant.sandbox, grant.profile)
            if renewing.contains(key) || waiting.contains(key) { continue }
            if now >= grant.grantUntil {
                let name = grant.sandbox
                stop(sandbox: name, profile: grant.profile) { error in
                    if let error = error { self.onError?(name, error) }
                }
                continue
            }

            if grant.keyExpiration.timeIntervalSince(now) < GrantManager.renewMargin(grant) {
                renew(grant)
            }
        }
        scheduleNext()
    }

    private func renew(_ grant: Grant) {
        guard let config = try? Config.load() else { return }
        let key = GrantManager.key(grant.sandbox, grant.profile)
        renewing.insert(key)
        DispatchQueue.global().async {
            // sbx exec は、止まっているサンドボックスを、起動してしまう。動いているときだけ、更新する
            let state = SandboxLister.state(of: grant.sandbox)
            if state != .running {
                DispatchQueue.main.async {
                    self.renewing.remove(key)
                    switch state {
                    case .missing:
                        self.grants.removeValue(forKey: key)   // サンドボックスが無い: 記録を捨てる
                        self.save()
                    case .notRunning:
                        self.waiting.insert(key)               // 動いたとき（MCP の呼び出しが来たとき）に、再開する
                    default:
                        break   // 状態を読めなかっただけ（一時的な失敗）。止めずに、30 秒後に、もう一度、試す
                    }
                    self.scheduleNext()
                }
                return
            }
            do {
                let credentials = try GrantManager.issue(
                    role: grant.role, sandbox: grant.sandbox, config: config,
                    remainingSeconds: grant.grantUntil.timeIntervalSinceNow
                )
                // 書き込みは、同じプロファイルへの、ほかの操作（付与、ロールの変更、停止）と、1 つずつ行う
                let lock = NamedLocks.lock(for: key)
                lock.lock()
                defer { lock.unlock() }
                // 更新している間に、ロールの変更や停止があった場合は、書かない（新しい状態を、古い鍵で、上書きしないため）
                let stillCurrent = DispatchQueue.main.sync {
                    self.grants[key]?.role.arn == grant.role.arn
                }
                guard stillCurrent else {
                    DispatchQueue.main.async {
                        self.renewing.remove(key)
                        self.scheduleNext()
                    }
                    return
                }
                try SandboxEnv.writeProfile(
                    sandbox: grant.sandbox, profile: grant.profile,
                    credentials: credentials, region: config.awsRegion
                )
                DispatchQueue.main.async {
                    if var current = self.grants[key], current.role.arn == grant.role.arn {
                        current.keyExpiration = credentials.expiration
                        self.grants[key] = current
                        self.save()
                    }
                    self.renewing.remove(key)
                    self.scheduleNext()
                }
            } catch {
                // サンドボックスが、無くなっているときは、記録を捨てる（更新を、続けない）
                let gone = SandboxLister.isGone(grant.sandbox)
                DispatchQueue.main.async {
                    self.renewing.remove(key)
                    if gone {
                        self.grants.removeValue(forKey: key)
                        self.save()
                    } else {
                        self.onError?(grant.sandbox, error)
                    }
                    self.scheduleNext()   // 失敗したときは、30 秒後に、再試行する
                }
            }
        }
    }

    // MARK: - 鍵の発行

    // 鍵の期限（秒）。ロールの期限を上限に、付与の残り時間を超えないようにする。ただし、AWS の最小は 900 秒。
    // 残り時間が、極端に大きい、無限、数でない、のときも、落ちない（Int に直す前に、ロールの期限で、抑える）
    static func keyDuration(role: RoleConfig, remainingSeconds: TimeInterval) -> Int {
        let roleSeconds = role.durationSeconds ?? 3600
        let capped = remainingSeconds.isNaN ? Double(roleSeconds) : min(max(remainingSeconds, 0), Double(roleSeconds))
        return max(900, min(roleSeconds, Int(capped)))
    }

    static func issue(
        role: RoleConfig,
        sandbox: String,
        config: Config,
        remainingSeconds: TimeInterval
    ) throws -> IssuedCredentials {
        let duration = keyDuration(role: role, remainingSeconds: remainingSeconds)
        let sessionName = "sbx-" + sandbox.replacingOccurrences(
            of: "[^A-Za-z0-9_=,.@-]", with: "-", options: .regularExpression
        )

        var command = "aws sts assume-role"
        if let profile = config.awsProfile { command += " --profile " + Shell.quote(profile) }
        if let region = config.awsRegion { command += " --region " + Shell.quote(region) }
        command += " --role-arn " + Shell.quote(role.arn)
        command += " --role-session-name " + Shell.quote(sessionName)
        command += " --duration-seconds \(duration) --output json"

        let result = Shell.run(command)
        guard result.status == 0 else {
            throw AppError(message: "assume-role に失敗しました: \(result.error.trimmingCharacters(in: .whitespacesAndNewlines))")
        }

        guard
            let object = try? JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any],
            let credentials = object["Credentials"] as? [String: Any],
            let accessKeyId = credentials["AccessKeyId"] as? String,
            let secretAccessKey = credentials["SecretAccessKey"] as? String,
            let sessionToken = credentials["SessionToken"] as? String,
            let expirationText = credentials["Expiration"] as? String,
            let expiration = parseDate(expirationText)
        else {
            throw AppError(message: "assume-role の出力を読めません")
        }

        return IssuedCredentials(
            accessKeyId: accessKeyId,
            secretAccessKey: secretAccessKey,
            sessionToken: sessionToken,
            expiration: expiration
        )
    }

    private static func parseDate(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}
