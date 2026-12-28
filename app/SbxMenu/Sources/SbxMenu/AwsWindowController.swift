import AppKit

// 「AWS の認証情報の付与」の画面。
// 上: Claude からの頼み（MCP）を待たずに、ユーザーが、先に付与するための操作
//     サンドボックスの一覧（付与中のロールと、期限つき）、ロールと時間の選択、付与・ロールの変更・停止のボタン
// 下: 「常に許可」の一覧と、取り消しのボタン
final class AwsWindowController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private let grants: GrantManager
    private let window: NSWindow

    private let table = NSTableView()
    private let rolePopup = NSPopUpButton(frame: NSRect(x: 70, y: 254, width: 150, height: 26), pullsDown: false)
    private let minutesPopup = NSPopUpButton(frame: NSRect(x: 270, y: 254, width: 110, height: 26), pullsDown: false)
    private let profileField = NSTextField(frame: NSRect(x: 475, y: 254, width: 145, height: 24))
    private let grantButton = NSButton(title: "付与（同じ名前なら、ロールの変更）", target: nil, action: nil)
    private let stopButton = NSButton(title: "このサンドボックスの付与を停止", target: nil, action: nil)

    private let alwaysTable = NSTableView()
    private let revokeButton = NSButton(title: "取り消し", target: nil, action: nil)

    // 「常に許可」の、1 回の許可の時間（値、増減の矢印、単位）。行を選ぶと、その行の時間が入り、「変更」で保存する
    private let alwaysValueField = NSTextField(frame: NSRect(x: 216, y: 44, width: 56, height: 24))
    private let alwaysStepper = NSStepper(frame: NSRect(x: 276, y: 42, width: 19, height: 28))
    private let alwaysUnitPopup = NSPopUpButton(frame: NSRect(x: 300, y: 43, width: 76, height: 26), pullsDown: false)
    private let alwaysChangeButton = NSButton(title: "変更", target: nil, action: nil)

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
            ("sandbox", "サンドボックス", 180),
            ("role", "付与中（プロファイル → ロール）", 270),
            ("until", "付与の終わり", 130),
        ], to: table)
        sandboxScroll.documentView = table
        content.addSubview(sandboxScroll)

        let roleLabel = NSTextField(labelWithString: "ロール:")
        roleLabel.frame = NSRect(x: 20, y: 258, width: 50, height: 20)
        content.addSubview(roleLabel)
        content.addSubview(rolePopup)

        let timeLabel = NSTextField(labelWithString: "時間:")
        timeLabel.frame = NSRect(x: 228, y: 258, width: 40, height: 20)
        content.addSubview(timeLabel)
        content.addSubview(minutesPopup)

        let profileLabel = NSTextField(labelWithString: "プロファイル:")
        profileLabel.frame = NSRect(x: 390, y: 258, width: 85, height: 20)
        content.addSubview(profileLabel)
        profileField.placeholderString = "例: readonly（必須）"
        content.addSubview(profileField)

        grantButton.frame = NSRect(x: 20, y: 216, width: 260, height: 32)
        stopButton.frame = NSRect(x: 290, y: 216, width: 230, height: 32)
        grantButton.target = self
        grantButton.action = #selector(grantTapped)   // 付与と、ロールの変更は、同じ処理（同じプロファイル名なら、別のロールの鍵に書き換わる）
        stopButton.target = self
        stopButton.action = #selector(stopTapped)
        content.addSubview(grantButton)
        content.addSubview(stopButton)

        // 下: 「常に許可」の一覧と、取り消し
        let alwaysLabel = NSTextField(labelWithString: "「常に許可」（Claude が頼むと、承認なしで付与される、サンドボックスとプロファイルとロールの組み合わせ）")
        alwaysLabel.frame = NSRect(x: 20, y: 182, width: 600, height: 20)
        content.addSubview(alwaysLabel)

        let alwaysScroll = NSScrollView(frame: NSRect(x: 20, y: 78, width: 600, height: 100))
        alwaysScroll.hasVerticalScroller = true
        alwaysScroll.borderType = .bezelBorder
        addColumns([
            ("alwaysSandbox", "サンドボックス", 180),
            ("alwaysProfile", "プロファイル", 130),
            ("alwaysRole", "ロール", 140),
            ("alwaysMinutes", "1 回の許可", 100),
        ], to: alwaysTable)
        alwaysScroll.documentView = alwaysTable
        content.addSubview(alwaysScroll)

        revokeButton.frame = NSRect(x: 20, y: 40, width: 100, height: 32)
        revokeButton.target = self
        revokeButton.action = #selector(revokeTapped)
        content.addSubview(revokeButton)

        let alwaysTimeLabel = NSTextField(labelWithString: "1 回の許可:")
        alwaysTimeLabel.frame = NSRect(x: 136, y: 47, width: 78, height: 20)
        content.addSubview(alwaysTimeLabel)

        alwaysValueField.alignment = .right
        alwaysValueField.delegate = self
        content.addSubview(alwaysValueField)

        alwaysStepper.minValue = 1
        alwaysStepper.maxValue = 1_000_000
        alwaysStepper.increment = 1
        alwaysStepper.valueWraps = false
        alwaysStepper.target = self
        alwaysStepper.action = #selector(alwaysStepperChanged)
        content.addSubview(alwaysStepper)

        alwaysUnitPopup.addItems(withTitles: DurationUnit.allCases.map { $0.title })
        alwaysUnitPopup.target = self
        alwaysUnitPopup.action = #selector(alwaysUnitChanged)
        content.addSubview(alwaysUnitPopup)

        alwaysChangeButton.frame = NSRect(x: 384, y: 40, width: 80, height: 32)
        alwaysChangeButton.target = self
        alwaysChangeButton.action = #selector(alwaysChangeTapped)
        content.addSubview(alwaysChangeButton)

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
                let existing = SandboxLister.existingNames()   // 確実に読めたときだけ、値が入る
                DispatchQueue.main.async {
                    self.applySandboxes(list)
                    self.pruneAlwaysAllow(existing: existing)
                }
            } catch {
                DispatchQueue.main.async {
                    self.messageLabel.stringValue = "サンドボックスの一覧を取れません: \(error)"
                }
            }
        }
    }

    // 存在しないサンドボックスの「常に許可」を消す（同じ名前の、新しいサンドボックスに、効いてしまわないため）。
    // 一覧が、確実に、読めなかったとき（existing が nil）は、何も消さない
    private func pruneAlwaysAllow(existing: Set<String>?) {
        guard let existing = existing else { return }
        let removed = AlwaysAllowStore.prune(existing: existing)
        guard !removed.isEmpty else { return }
        alwaysEntries = AlwaysAllowStore.load()
        alwaysTable.reloadData()
        let names = Set(removed.map { $0.sandbox }).sorted().joined(separator: "、")
        messageLabel.stringValue = "存在しないサンドボックス（\(names)）の「常に許可」を、\(removed.count) 件、消しました。"
        updateButtons()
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
        let active = selected.map { !grants.grants(for: $0.name).isEmpty } ?? false
        grantButton.isEnabled = selected != nil && config != nil
        stopButton.isEnabled = active
        revokeButton.isEnabled = selectedAlwaysEntry != nil

        let hasAlways = selectedAlwaysEntry != nil
        alwaysValueField.isEnabled = hasAlways
        alwaysStepper.isEnabled = hasAlways
        alwaysUnitPopup.isEnabled = hasAlways
        alwaysChangeButton.isEnabled = hasAlways && alwaysEnteredMinutes != nil
    }

    // MARK: - 「常に許可」の、1 回の許可の時間

    private var alwaysSelectedUnit: DurationUnit {
        let index = alwaysUnitPopup.indexOfSelectedItem
        return (index >= 0 && index < DurationUnit.allCases.count) ? DurationUnit.allCases[index] : .minute
    }

    // 入力された時間（分）。値が 1 以上の整数で、分に直しても、あふれないときだけ、有効
    private var alwaysEnteredMinutes: Int? {
        let text = alwaysValueField.stringValue.trimmingCharacters(in: .whitespaces)
        guard let value = Int(text) else { return nil }
        return DurationUnit.minutes(value: value, unit: alwaysSelectedUnit)
    }

    // 選んだ行の時間を、入力の部品に入れる
    private func loadSelectedAlwaysMinutes() {
        guard let entry = selectedAlwaysEntry else {
            alwaysValueField.stringValue = ""
            return
        }
        let parts = DurationUnit.split(minutes: entry.minutes)
        alwaysValueField.stringValue = String(parts.value)
        alwaysStepper.doubleValue = min(max(Double(parts.value), 1), alwaysStepper.maxValue)
        if let index = DurationUnit.allCases.firstIndex(of: parts.unit) {
            alwaysUnitPopup.selectItem(at: index)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        if let value = Int(alwaysValueField.stringValue.trimmingCharacters(in: .whitespaces)) {
            alwaysStepper.doubleValue = min(max(Double(value), 1), alwaysStepper.maxValue)
        }
        updateButtons()
    }

    @objc private func alwaysStepperChanged() {
        alwaysValueField.stringValue = String(Int(alwaysStepper.doubleValue))
        updateButtons()
    }

    @objc private func alwaysUnitChanged() {
        updateButtons()
    }

    @objc private func alwaysChangeTapped() {
        guard let entry = selectedAlwaysEntry, let minutes = alwaysEnteredMinutes else { return }
        let row = alwaysTable.selectedRow
        AlwaysAllowStore.setMinutes(minutes, for: entry)
        alwaysEntries = AlwaysAllowStore.load()
        alwaysTable.reloadData()
        if row >= 0, row < alwaysEntries.count {
            alwaysTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        messageLabel.stringValue = "「\(entry.sandbox)」の、プロファイル「\(entry.profile)」と「\(entry.role)」の、1 回の許可を、\(DurationUnit.label(minutes: minutes))に、変えました。次に、自動で許可されるときから、この時間になります（今、付与中の分は、変わりません）。"
        updateButtons()
    }

    // MARK: - ボタン

    @objc private func grantTapped() {
        guard
            let sandbox = selectedSandbox,
            let role = selectedRole,
            let minutes = selectedMinutes,
            let config = config
        else { return }

        // プロファイル名は、必須（省略して、default などに、補わない）
        let profile = profileField.stringValue.trimmingCharacters(in: .whitespaces)
        guard SandboxEnv.isValidProfileName(profile) else {
            messageLabel.stringValue = "プロファイル名を、入力してください（英数字と - _ だけ、32 文字まで）"
            return
        }

        messageLabel.stringValue = "「\(sandbox.name)」に、プロファイル「\(profile)」で、「\(role.name)」を付与しています…"
        grants.grant(sandbox: sandbox.name, profile: profile, role: role, minutes: minutes, config: config) { error in
            if let error = error {
                self.messageLabel.stringValue = "付与に失敗しました（\(sandbox.name)）"
                TextDialog.show(title: "付与に失敗しました（\(sandbox.name)）", text: "\(error)")
            } else {
                self.messageLabel.stringValue = "「\(sandbox.name)」に、プロファイル「\(profile)」で、「\(role.name)」を、\(Config.label(minutes: minutes))、付与しました。aws --profile \(profile) … で、使えます。"
            }
            self.table.reloadData()
            self.updateButtons()
        }
    }

    @objc private func stopTapped() {
        guard let sandbox = selectedSandbox else { return }
        for grant in grants.grants(for: sandbox.name) {
            grants.stop(sandbox: sandbox.name, profile: grant.profile) { error in
                if let error = error {
                    TextDialog.show(title: "停止に失敗しました（\(sandbox.name)、\(grant.profile)）", text: "\(error)")
                }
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
        AlwaysAllowStore.remove(entry)
        alwaysEntries = AlwaysAllowStore.load()
        alwaysTable.reloadData()
        messageLabel.stringValue = "「\(entry.sandbox)」の、プロファイル「\(entry.profile)」と「\(entry.role)」の「常に許可」を、取り消しました。付与中の分は、止まりません（上の「停止」で止められます）。"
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
            case "alwaysProfile": return entry.profile
            case "alwaysRole": return entry.role
            case "alwaysMinutes": return DurationUnit.label(minutes: entry.minutes)
            default: return nil
            }
        }

        guard row < sandboxes.count else { return nil }
        let sandbox = sandboxes[row]
        let active = grants.grants(for: sandbox.name)

        switch columnId {
        case "sandbox":
            return sandbox.name
        case "role":
            if active.isEmpty { return "（付与なし）" }
            return active.map { "\($0.profile) → \($0.role.name)" }.joined(separator: "、")
        case "until":
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            return active.map { formatter.string(from: $0.grantUntil) }.joined(separator: "、")
        default:
            return nil
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if (notification.object as? NSTableView) === alwaysTable {
            loadSelectedAlwaysMinutes()
        }
        updateButtons()
    }
}
