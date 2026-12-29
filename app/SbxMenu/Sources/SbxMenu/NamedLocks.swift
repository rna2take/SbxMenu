import Foundation

// 名前ごとの、排他ロック。同じ名前（サンドボックスと、プロファイルの組、サンドボックス）に対する処理を、1 つずつ、行うために使う
enum NamedLocks {
    private static let guardLock = NSLock()
    private static var locks: [String: NSLock] = [:]

    static func lock(for name: String) -> NSLock {
        guardLock.lock(); defer { guardLock.unlock() }
        if let existing = locks[name] { return existing }
        let created = NSLock()
        locks[name] = created
        return created
    }
}
