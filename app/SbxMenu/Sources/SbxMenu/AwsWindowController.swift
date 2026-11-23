import AppKit

// 「AWS の認証情報の付与」の画面。
// 上: Claude からの頼み（MCP）を待たずに、ユーザーが、先に付与するための操作
//     サンドボックスの一覧（付与中のロールと、期限つき）、ロールと時間の選択、付与・ロールの変更・停止のボタン
// 下: 「常に許可」の一覧と、取り消しのボタン
final class AwsWindowController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let grants: GrantManager
    private let window: NSWindow

    private let table = NSTableView()
    private let rolePopup = NSPopUpButton(frame: NSRect(x: 70, y: 254, width: 220, height: 26), pullsDown: false)
    private let minutesPopup = NSPopUpButton(frame: NSRect(x: 380, y: 254, width: 140, height: 26), pullsDown: false)
    private let grantButton = NSButton(title: "付与", target: nil, action: nil)
    private let changeButton = NSButton(title: "ロールを変更", target: nil, action: nil)
    private let stopButton = NSButton(title: "停止", target: nil, action: nil)

    private let alwaysTable = NSTableView()
    private let revokeButton = NSButton(title: "取り消し", target: nil, action: nil)

    private let messageLabel = NSTextField(wrappingLabelWithString: "")

    private var sandboxes: [Sandbox] = []
    private var alwaysEntries: [AlwaysAllowEntry] = []
    private var config: Config?

    private static let width: CGFloat = 640
    private static let height: CGFloat = 580

    init(grants: GrantManager) {
        self.grants = grants
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: AwsWindowController.width, height: AwsWindowController.height),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.title = "AWS の認証情報の付与"
        window.isReleasedWhenClosed = false
        window.delegate = self
        buildContent()
    }

    // MARK: - 画面の組み立て

    private func addColumns(_ columns: [(id: String, title: String, width: CGFloat)], to table: NSTableView) {
        for column in columns {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
            tableColumn.title = column.title
            tableColumn.width = column.width
            table.addTableColumn(tableColumn)
        }
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = true
    }

    private func buildContent() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: AwsWindowController.width, height: AwsWindowController.height))

        // 上: サンドボックスの一覧と、付与の操作
        let sandboxScroll = NSScrollView(frame: NSRect(x: 20, y: 300, width: 600, height: 250))
        sandboxScroll.hasVerticalScroller = true
        sandboxScroll.borderType = .bezelBorder
        addColumns([
            ("sandbox", "サンドボックス", 220),
            ("role", "付与中のロール", 180),
            ("until", "付与の終わり", 160),
        ], to: table)
        sandboxScroll.documentView = table
        content.addSubview(sandboxScroll)

        let roleLabel = NSTextField(labelWithString: "ロール:")
        roleLabel.frame = NSRect(x: 20, y: 258, width: 50, height: 20)
        content.addSubview(roleLabel)
        content.addSubview(rolePopup)

        let timeLabel = NSTextField(labelWithString: "時間:")
        timeLabel.frame = NSRect(x: 335, y: 258, width: 40, height: 20)
        content.addSubview(timeLabel)
        content.addSubview(minutesPopup)

        grantButton.frame = NSRect(x: 20, y: 216, width: 100, height: 32)
        changeButton.frame = NSRect(x: 130, y: 216, width: 140, height: 32)
        stopButton.frame = NSRect(x: 280, y: 216, width: 100, height: 32)
        grantButton.target = self
        grantButton.action = #selector(grantTapped)
        changeButton.target = self
        changeButton.action = #selector(grantTapped)   // 付与と、ロールの変更は、同じ処理（環境変数を、選んだロールの鍵にする）
        stopButton.target = self
        stopButton.action = #selector(stopTapped)
        content.addSubview(grantButton)
        content.addSubview(changeButton)
        content.addSubview(stopButton)

        // 下: 「常に許可」の一覧と、取り消し
        let alwaysLabel = NSTextField(labelWithString: "「常に許可」（Claude が頼むと、承認なしで付与される組み合わせ）")
        alwaysLabel.frame = NSRect(x: 20, y: 182, width: 600, height: 20)
        content.addSubview(alwaysLabel)

        let alwaysScroll = NSScrollView(frame: NSRect(x: 20, y: 78, width: 600, height: 100))
        alwaysScroll.hasVerticalScroller = true
        alwaysScroll.borderType = .bezelBorder
        addColumns([
            ("alwaysSandbox", "サンドボックス", 300),
            ("alwaysRole", "ロール", 260),
        ], to: alwaysTable)
        alwaysScroll.documentView = alwaysTable
        content.addSubview(alwaysScroll)

        revokeButton.frame = NSRect(x: 20, y: 40, width: 100, height: 32)
        revokeButton.target = self
        revokeButton.action = #selector(revokeTapped)
        content.addSubview(revokeButton)

        messageLabel.frame = NSRect(x: 20, y: 4, width: 600, height: 32)
        messageLabel.textColor = .secondaryLabelColor
        content.addSubview(messageLabel)

        window.contentView = content
        updateButtons()
    }

    // MARK: - 表示と更新

    func show() {
        reload()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // 設定とサンドボックスの一覧と、「常に許可」を読み直して、表に反映する（画面を開いたときだけ）
    private func reload() {
        do {
            let loaded = try Config.load()
            rolePopup.removeAllItems()
            rolePopup.addItems(withTitles: loaded.roles.map { $0.name })
            minutesPopup.removeAllItems()
            minutesPopup.addItems(withTitles: loaded.minutesOptions.map { Config.label(minutes: $0) })
            if let index = loaded.minutesOptions.firstIndex(of: loaded.defaultMinutes) {
                minutesPopup.selectItem(at: index)
            }
            config = loaded
        } catch {
            config = nil
            rolePopup.removeAllItems()
            minutesPopup.removeAllItems()
            messageLabel.stringValue = "\(error)\nメニューの「設定ファイルを開く」で、設定を作ってください。"
        }

        alwaysEntries = AlwaysAllowStore.load()
        alwaysTable.reloadData()
        updateButtons()

        DispatchQueue.global().async {
            do {
                let list = try SandboxLister.list()
                DispatchQueue.main.async { self.applySandboxes(list) }
            } catch {
                DispatchQueue.main.async {
                    self.messageLabel.stringValue = "サンドボックスの一覧を取れません: \(error)"
                }
            }
        }
    }

    private func applySandboxes(_ list: [Sandbox]) {
        let selectedName = selectedSandbox?.name
        sandboxes = list
        table.reloadData()
        if let name = selectedName, let row = sandboxes.firstIndex(where: { $0.name == name }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        updateButtons()
    }

    private var selectedSandbox: Sandbox? {
        let row = table.selectedRow
        guard row >= 0, row < sandboxes.count else { return nil }
        return sandboxes[row]
    }

    private var selectedRole: RoleConfig? {
        guard let config = config else { return nil }
        let index = rolePopup.indexOfSelectedItem
        guard index >= 0, index < config.roles.count else { return nil }
        return config.roles[index]
    }

    private var selectedMinutes: Int? {
        guard let config = config else { return nil }
        let index = minutesPopup.indexOfSelectedItem
        guard index >= 0, index < config.minutesOptions.count else { return nil }
        return config.minutesOptions[index]
    }

    private var selectedAlwaysEntry: AlwaysAllowEntry? {
        let row = alwaysTable.selectedRow
        guard row >= 0, row < alwaysEntries.count else { return nil }
        return alwaysEntries[row]
    }

    private func updateButtons() {
        let selected = selectedSandbox
        let active = selected.flatMap { grants.grants[$0.name] } != nil
        grantButton.isEnabled = selected != nil && !active && config != nil
        changeButton.isEnabled = active && config != nil
        stopButton.isEnabled = active
        revokeButton.isEnabled = selectedAlwaysEntry != nil
    }

    // MARK: - ボタン

    @objc private func grantTapped() {
        guard
            let sandbox = selectedSandbox,
            let role = selectedRole,
            let minutes = selectedMinutes,
            let config = config
        else { return }

        messageLabel.stringValue = "「\(sandbox.name)」に、「\(role.name)」を付与しています…"
        grants.grant(sandbox: sandbox.name, role: role, minutes: minutes, config: config) { error in
            if let error = error {
                self.messageLabel.stringValue = "付与に失敗しました（\(sandbox.name)）"
                TextDialog.show(title: "付与に失敗しました（\(sandbox.name)）", text: "\(error)")
            } else {
                self.messageLabel.stringValue = "「\(sandbox.name)」に、「\(role.name)」を、\(Config.label(minutes: minutes))、付与しました。次に実行する Bash コマンドから、使えます。"
            }
            self.table.reloadData()
            self.updateButtons()
        }
    }

    @objc private func stopTapped() {
        guard let sandbox = selectedSandbox else { return }
        grants.stop(sandbox: sandbox.name) { error in
            if let error = error {
                TextDialog.show(title: "停止に失敗しました（\(sandbox.name)）", text: "\(error)")
            }
        }
        messageLabel.stringValue = "「\(sandbox.name)」の付与を停止しました。すでに発行した鍵は、期限まで使えます。"
        table.reloadData()
        updateButtons()
    }

    // 「常に許可」を取り消す。次に Claude が頼んだときから、また承認が出る。
    // すでに付与中のものは、止まらない（止めるには、上の「停止」）
    @objc private func revokeTapped() {
        guard let entry = selectedAlwaysEntry else { return }
        AlwaysAllowStore.remove(sandbox: entry.sandbox, role: entry.role)
        alwaysEntries = AlwaysAllowStore.load()
        alwaysTable.reloadData()
        messageLabel.stringValue = "「\(entry.sandbox)」と「\(entry.role)」の「常に許可」を、取り消しました。付与中の分は、止まりません（上の「停止」で止められます）。"
        updateButtons()
    }

    // MARK: - 表

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === alwaysTable ? alwaysEntries.count : sandboxes.count
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        let columnId = tableColumn?.identifier.rawValue

        if tableView === alwaysTable {
            guard row < alwaysEntries.count else { return nil }
            let entry = alwaysEntries[row]
            switch columnId {
            case "alwaysSandbox": return entry.sandbox
            case "alwaysRole": return entry.role
            default: return nil
            }
        }

        guard row < sandboxes.count else { return nil }
        let sandbox = sandboxes[row]
        let grant = grants.grants[sandbox.name]

        switch columnId {
        case "sandbox":
            return sandbox.name
        case "role":
            return grant?.role.name ?? "（付与なし）"
        case "until":
            guard let grant = grant else { return "" }
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            return formatter.string(from: grant.grantUntil) + " まで"
        default:
            return nil
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtons()
    }
}
