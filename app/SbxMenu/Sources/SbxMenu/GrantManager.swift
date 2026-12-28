import AppKit

// サンドボックスと、プロファイル名ごとに、指定したロールの一時的な鍵を発行して、
// サンドボックスの中の、AWS のプロファイル（credential_process）として書く。
// 付与の時間のあいだは、鍵の期限の前に、自動で作り直す。付与の時間が過ぎたら、プロファイルを消す。
// 1 つのサンドボックスに、名前の違うプロファイルを、複数、同時に付けられる。
//
// 期限の処理は、定期的に調べずに、次に何かが起きる時刻（付与の終わり、鍵の更新の時刻）に、1 回だけ動くタイマーで行う。
// Mac が、スリープから起きたときも、すぐに、確認する（スリープの間に、過ぎた期限を、取りこぼさないため）。
final class GrantManager {
    struct Grant {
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
    private var wakeObserver: NSObjectProtocol?

    var onError: ((String, Error) -> Void)?

    func start() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.tick()
        }
        tick()
    }

    // 次に、何かが起きる時刻（付与の終わり、または、鍵の更新を始める時刻）の、いちばん早いもの
    private func nextEventDate() -> Date? {
        var dates: [Date] = []
        for grant in grants.values where !renewing.contains(GrantManager.key(grant.sandbox, grant.profile)) {
            dates.append(grant.grantUntil)
            dates.append(grant.keyExpiration.addingTimeInterval(-GrantManager.renewMargin(grant)))
        }
        return dates.min()
    }

    // 鍵の更新を始める余裕（鍵の期限の、何秒前か）
    private static func renewMargin(_ grant: Grant) -> TimeInterval {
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
        DispatchQueue.global().async {
            do {
                let credentials = try GrantManager.issue(
                    role: role, sandbox: sandbox, config: config, remainingSeconds: until.timeIntervalSinceNow
                )
                try SandboxEnv.writeProfile(
                    sandbox: sandbox, profile: profile, credentials: credentials, region: config.awsRegion
                )
                DispatchQueue.main.async {
                    self.grants[GrantManager.key(sandbox, profile)] = Grant(
                        sandbox: sandbox, profile: profile, role: role,
                        grantUntil: until, keyExpiration: credentials.expiration
                    )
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
        grants.removeValue(forKey: GrantManager.key(sandbox, profile))
        scheduleNext()
        DispatchQueue.global().async {
            do {
                try SandboxEnv.removeProfile(sandbox: sandbox, profile: profile)
                DispatchQueue.main.async { completion?(nil) }
            } catch {
                // サンドボックスが、すでに、無いときは、消すものが、無いので、成功として扱う
                let gone = SandboxLister.isGone(sandbox)
                DispatchQueue.main.async { completion?(gone ? nil : error) }
            }
        }
    }

    // MARK: - 自動更新と、付与の終了

    private func tick() {
        let now = Date()
        for (_, grant) in grants {
            if renewing.contains(GrantManager.key(grant.sandbox, grant.profile)) { continue }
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
            do {
                let credentials = try GrantManager.issue(
                    role: grant.role, sandbox: grant.sandbox, config: config,
                    remainingSeconds: grant.grantUntil.timeIntervalSinceNow
                )
                try SandboxEnv.writeProfile(
                    sandbox: grant.sandbox, profile: grant.profile,
                    credentials: credentials, region: config.awsRegion
                )
                DispatchQueue.main.async {
                    // 更新している間に、ロールの変更や停止があった場合は、上書きしない
                    if var current = self.grants[key], current.role.arn == grant.role.arn {
                        current.keyExpiration = credentials.expiration
                        self.grants[key] = current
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
                    } else {
                        self.onError?(grant.sandbox, error)
                    }
                    self.scheduleNext()   // 失敗したときは、30 秒後に、再試行する
                }
            }
        }
    }

    // MARK: - 鍵の発行

    private static func issue(
        role: RoleConfig,
        sandbox: String,
        config: Config,
        remainingSeconds: TimeInterval
    ) throws -> IssuedCredentials {
        // 鍵の期限は、付与の残り時間を超えないようにする。ただし、AWS の最小は 900 秒
        let duration = max(900, min(role.durationSeconds ?? 3600, Int(remainingSeconds)))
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
