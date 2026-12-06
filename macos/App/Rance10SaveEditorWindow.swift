import AppKit
import SwiftUI

final class Rance10SaveEditorWindowController {
    static let shared = Rance10SaveEditorWindowController()
    private var window: NSWindow?

    var isVisible: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized
    }

    var isKeyWindow: Bool {
        window?.isKeyWindow == true
    }

    func toggle() {
        let headless = alicehub_macos_is_headless()
        if let existing = window, existing.isVisible && !existing.isMiniaturized {
            existing.orderOut(nil)
            if !headless {
                for w in NSApp.windows where w !== existing && w.isVisible && !w.isMiniaturized {
                    w.makeKeyAndOrderFront(nil)
                    break
                }
            }
        } else {
            show()
        }
    }

    func show() {
        let headless = alicehub_macos_is_headless()
        if let existing = window {
            if headless {
                existing.alphaValue = 0.0
                existing.ignoresMouseEvents = true
                existing.sharingType = .none
                existing.order(.below, relativeTo: 0)
            } else {
                if existing.isMiniaturized {
                    existing.deminiaturize(nil)
                }
                existing.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            return
        }
        let hosting = NSHostingController(rootView: Rance10SaveEditorRootView())
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "兰斯 10 · 存档与周回修改器"
        win.contentViewController = hosting
        // assigning the controller shrinks the window to the view's minimum size
        win.setContentSize(NSSize(width: 820, height: 620))
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 680, height: 480)
        win.center()
        if headless {
            win.alphaValue = 0.0
            win.ignoresMouseEvents = true
            win.sharingType = .none
            win.collectionBehavior.insert([.transient, .ignoresCycle, .stationary])
            win.animationBehavior = .none
            win.order(.below, relativeTo: 0)
        } else {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        self.window = win
    }
}

private struct Rance10SaveEditorRootView: View {
    @State private var editorSection = 0 // 0 = LocalSave, 1 = GlobalSave

    // LocalSave state
    @State private var saves: [URL] = []
    @State private var selectedSave: URL?
    @State private var searchQuery = ""
    @State private var originalScalarValues: [String: Int] = [:]
    @State private var originalArrayValues: [String: [Int]] = [:]
    @State private var draftValues: [String: String] = [:]
    @State private var sortedScalarKeys: [String] = []
    @State private var availableArrayKeys: [String] = []
    @State private var statusMessage: String?
    @State private var loadError: String?

    // GlobalSave state
    @State private var globalFields: [Rance10GlobalFieldSpec] = []
    @State private var globalOriginal: [String: String] = [:]
    @State private var globalDrafts: [String: String] = [:]
    @State private var globalSourcesText = ""
    @State private var globalStatusMessage: String?
    @State private var globalLoadError: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("修改类型", selection: $editorSection) {
                    Text("进度存档 (LocalSave)").tag(0)
                    Text("全局周回存档 (Global / Collection / CSD)").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 480)
                Spacer()
                Button("在访达中打开存档目录") {
                    Rance10Paths.ensureDirectories()
                    NSWorkspace.shared.open(Rance10Paths.saveDir)
                }
                Button("立即打包备份") {
                    do {
                        if let zip = try Rance10Bridge.requireBackupIfSaveDataNonEmpty(reason: "save_editor") {
                            let msg = "已备份至：\(zip.lastPathComponent)"
                            if editorSection == 0 { statusMessage = msg } else { globalStatusMessage = msg }
                        } else {
                            let msg = "当前 SaveData 目录为空，无需备份"
                            if editorSection == 0 { statusMessage = msg } else { globalStatusMessage = msg }
                        }
                    } catch {
                        let msg = error.localizedDescription
                        if editorSection == 0 { statusMessage = msg } else { globalStatusMessage = msg }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Divider()

            if editorSection == 0 {
                HSplitView {
                    sidebar
                        .frame(minWidth: 210, maxWidth: 260)
                    localDetailPane
                        .frame(minWidth: 460)
                }
            } else {
                globalDetailPane
            }
        }
        .onAppear {
            reloadSaveList()
            reloadGlobalSave()
        }
        .onChange(of: editorSection) { _, newTab in
            if newTab == 0 {
                reloadSaveList()
            } else {
                reloadGlobalSave()
            }
        }
    }

    // MARK: - LocalSave Pane

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("进度存档列表")
                    .font(.headline)
                Spacer()
                Button("刷新") {
                    reloadSaveList()
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            if saves.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("当前暂无进度存档。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("您可以在游戏中保存任意进度后点击「刷新」，或从菜单栏导入已有存档。")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .padding(12)
                Spacer()
            } else {
                List(saves, id: \.self, selection: $selectedSave) { url in
                    Text(url.lastPathComponent)
                        .font(.system(size: 13, design: .monospaced))
                }
                .onChange(of: selectedSave) { _, newURL in
                    if let u = newURL {
                        loadLocalSave(u)
                    }
                }
            }
        }
    }

    private var localDetailPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let saveURL = selectedSave {
                HStack {
                    Text("正在编辑：\(saveURL.lastPathComponent)")
                        .font(.headline)
                    Spacer()
                    TextField("搜索字段（如：卡牌 / 食券 / 兵力 / 四国）", text: $searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                }

                HStack(spacing: 10) {
                    Button("预设：全卡牌叠满 99 + 角色五星") {
                        draftValues["setCardCount"] = "99"
                        draftValues["cardAtkBonus"] = "999"
                        draftValues["cardHpBonus"] = "999"
                        draftValues["setCharStar"] = "5"
                        draftValues["setCharExp"] = "999999"
                        statusMessage = "已填入卡牌与角色强化预设，点击「写入存档 (⌘S)」生效"
                    }
                    Button("预设：食券/勋章/打火机 999") {
                        draftValues["foodTicket"] = "999"
                        draftValues["honor"] = "999"
                        draftValues["friendPoint"] = "999"
                        draftValues["hannyZippo"] = "999"
                        statusMessage = "已填入资源预设，点击「写入存档 (⌘S)」生效"
                    }
                    Spacer()
                    Button("写入存档 (⌘S)") {
                        saveLocalChanges(to: saveURL)
                    }
                    .keyboardShortcut("s", modifiers: [.command])
                }

                if let msg = statusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundColor(.accentColor)
                }

                if let err = loadError {
                    Text(err)
                        .foregroundColor(.red)
                    Spacer()
                } else {
                    Divider()
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(filteredArrayKeys, id: \.self) { key in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(Rance10Bridge.saveFieldLabels[key] ?? key)
                                            .font(.system(size: 13))
                                        Text("\(key)（4 个整数，逗号分隔）")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    TextField(
                                        "例如：300, 300, 300, 300",
                                        text: Binding(
                                            get: { draftValues[key] ?? "" },
                                            set: { draftValues[key] = $0 }
                                        )
                                    )
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 210)
                                }
                                .padding(.horizontal, 6)
                            }
                            ForEach(filteredScalarKeys, id: \.self) { key in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(Rance10Bridge.saveFieldLabels[key] ?? key)
                                            .font(.system(size: 13))
                                        Text(key)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    TextField(
                                        "",
                                        text: Binding(
                                            get: { draftValues[key] ?? "" },
                                            set: { draftValues[key] = $0 }
                                        )
                                    )
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 150)
                                }
                                .padding(.horizontal, 6)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } else {
                VStack(spacing: 10) {
                    Spacer()
                    Text("请在左侧选择一个进度存档进行编辑")
                        .foregroundColor(.secondary)
                    Text("提示：保存后在游戏内重新读取该号位存档即可立即生效。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(14)
    }

    // MARK: - GlobalSave Pane

    private var globalDetailPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("全局周回与实绩存档编辑")
                        .font(.headline)
                    if !globalSourcesText.isEmpty {
                        Text("已识别文件：\(globalSourcesText)（修改保存后重启游戏生效）")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                Button("重新读取") {
                    reloadGlobalSave()
                }
                Button("填入周回满强化预设") {
                    for f in globalFields {
                        if f.isDecimal {
                            globalDrafts[f.key] = String(format: "%.1f", f.maxDefault)
                        } else {
                            globalDrafts[f.key] = String(Int(f.maxDefault))
                        }
                    }
                    globalStatusMessage = "已填入周回满强化预设，点击「写入全局存档 (⌘S)」保存"
                }
                .disabled(globalFields.isEmpty)
                Button("写入全局存档 (⌘S)") {
                    saveGlobalChanges()
                }
                .keyboardShortcut("s", modifiers: [.command])
                .disabled(globalFields.isEmpty)
            }

            if let msg = globalStatusMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundColor(.accentColor)
            }

            if let err = globalLoadError {
                VStack(alignment: .leading, spacing: 8) {
                    Text(err)
                        .foregroundColor(.secondary)
                    Text("启动一次《兰斯 10》或导入全回想解锁存档后，系统会自动生成全局存档文件。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                }
            } else {
                Divider()
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(globalFields) { field in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(field.label)
                                        .font(.system(size: 13))
                                    Text(field.isBatch ? "\(field.key)（批量覆写项，留空则不改动）" : field.key)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                TextField(
                                    field.isBatch ? "不修改" : "0",
                                    text: Binding(
                                        get: { globalDrafts[field.key] ?? "" },
                                        set: { globalDrafts[field.key] = $0 }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 160)
                            }
                            .padding(.horizontal, 6)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(14)
    }

    // MARK: - Helpers

    private var filteredScalarKeys: [String] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sortedScalarKeys }
        return sortedScalarKeys.filter { key in
            let label = (Rance10Bridge.saveFieldLabels[key] ?? "").lowercased()
            return key.lowercased().contains(q) || label.contains(q)
        }
    }

    private var filteredArrayKeys: [String] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return availableArrayKeys }
        return availableArrayKeys.filter { key in
            let label = (Rance10Bridge.saveFieldLabels[key] ?? "").lowercased()
            return key.lowercased().contains(q) || label.contains(q)
        }
    }

    private func reloadSaveList() {
        saves = Rance10Bridge.listProgressSaves()
        if selectedSave == nil || !saves.contains(where: { $0 == selectedSave }) {
            selectedSave = saves.first
        }
        if let u = selectedSave {
            loadLocalSave(u)
        }
    }

    private func loadLocalSave(_ url: URL) {
        let summary = Rance10Bridge.readLocalSaveSummary(url)
        guard (summary["valid"] as? Bool) == true else {
            loadError = "无法解析该存档文件：\(summary["error"] as? String ?? "未知格式错误")"
            return
        }
        var origScalars: [String: Int] = [:]
        for key in Rance10Bridge.writableSaveKeys {
            if let v = Rance10Bridge.intValue(summary[key]) {
                origScalars[key] = v
            }
        }
        for batchKey in ["allStatusPer", "setCardCount", "addCardCount", "cardAtkBonus", "cardHpBonus", "setCharStar", "setCharExp"] where origScalars[batchKey] == nil {
            origScalars[batchKey] = 0
        }

        var origArrays: [String: [Int]] = [:]
        var arrOrder: [String] = []
        for aKey in Rance10Bridge.arraySaveKeys {
            if let arr = Rance10Bridge.intArrayValue(summary[aKey]), arr.count == 4 {
                origArrays[aKey] = arr
                arrOrder.append(aKey)
            }
        }

        let keys = origScalars.keys.sorted { a, b in
            let la = Rance10Bridge.saveFieldLabels[a] ?? a
            let lb = Rance10Bridge.saveFieldLabels[b] ?? b
            return la.localizedStandardCompare(lb) == .orderedAscending
        }
        originalScalarValues = origScalars
        originalArrayValues = origArrays
        var drafts = origScalars.mapValues(String.init)
        for (aKey, arr) in origArrays {
            drafts[aKey] = arr.map(String.init).joined(separator: ", ")
        }
        draftValues = drafts
        sortedScalarKeys = keys
        availableArrayKeys = arrOrder
        loadError = nil
    }

    private func parseFourInts(_ raw: String) -> [Int]? {
        let parts = raw
            .replacingOccurrences(of: "，", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard parts.count == 4 else { return nil }
        var nums: [Int] = []
        for p in parts {
            guard let v = Int(p) else { return nil }
            nums.append(v)
        }
        return nums
    }

    private func saveLocalChanges(to url: URL) {
        var changes: [String: Any] = [:]
        for aKey in availableArrayKeys {
            guard let raw = draftValues[aKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else { continue }
            guard let parsed = parseFourInts(raw) else {
                statusMessage = "字段「\(Rance10Bridge.saveFieldLabels[aKey] ?? aKey)」需要填写 4 个以逗号分隔的整数"
                return
            }
            if parsed != originalArrayValues[aKey] {
                changes[aKey] = parsed
            }
        }
        for key in sortedScalarKeys {
            guard let raw = draftValues[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else { continue }
            guard let val = Int(raw) else {
                statusMessage = "字段「\(Rance10Bridge.saveFieldLabels[key] ?? key)」不是有效整数"
                return
            }
            if val != originalScalarValues[key] {
                changes[key] = val
            }
        }
        guard !changes.isEmpty else {
            statusMessage = "没有修改任何数值"
            return
        }
        do {
            try Rance10Bridge.writeLocalSave(url, changes: changes)
            loadLocalSave(url)
            statusMessage = "成功写入 \(changes.count) 项修改（已自动备份至 Backups 与 .mod.bak）"
        } catch {
            statusMessage = "保存失败：\(error.localizedDescription)"
        }
    }

    private func reloadGlobalSave() {
        let info = Rance10Bridge.readGlobalSaveSummary()
        var sources: Set<String> = []
        var names: [String] = []
        if (info["hasGlobal"] as? Bool) == true {
            sources.insert("hasGlobal")
            names.append("GlobalSave.asd")
        }
        if (info["hasCollection"] as? Bool) == true {
            sources.insert("hasCollection")
            names.append("Collection.asd")
        }
        if (info["hasCommonSystemData"] as? Bool) == true {
            sources.insert("hasCommonSystemData")
            names.append("CommonSystemData.sav")
        }
        guard !sources.isEmpty else {
            globalFields = []
            globalOriginal = [:]
            globalDrafts = [:]
            globalSourcesText = ""
            globalLoadError = "当前 SaveData 目录中暂无全局周回存档（GlobalSave.asd / Collection.asd / CommonSystemData.sav）。"
            return
        }
        globalSourcesText = names.joined(separator: " · ")
        let activeFields = Rance10Bridge.globalSaveFields.filter { spec in
            guard let req = spec.requiredSource else { return true }
            return sources.contains(req)
        }
        var orig: [String: String] = [:]
        for f in activeFields {
            if f.isBatch {
                orig[f.key] = ""
            } else if f.isDecimal, let num = info[f.key] as? NSNumber {
                orig[f.key] = String(format: "%.2f", num.doubleValue)
            } else if let num = info[f.key] as? NSNumber {
                orig[f.key] = String(num.intValue)
            } else {
                orig[f.key] = "0"
            }
        }
        globalFields = activeFields
        globalOriginal = orig
        globalDrafts = orig
        globalLoadError = nil
    }

    private func saveGlobalChanges() {
        var changes: [String: Any] = [:]
        for f in globalFields {
            let raw = (globalDrafts[f.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty, raw != globalOriginal[f.key] else { continue }
            if f.isDecimal {
                guard let d = Double(raw), d.isFinite else {
                    globalStatusMessage = "字段「\(f.label)」数值无效"
                    return
                }
                changes[f.key] = d
            } else {
                guard let n = Int32(raw), (!f.isBatch || n >= 0), (!f.isFlag || n == 0 || n == 1) else {
                    globalStatusMessage = "字段「\(f.label)」数值无效\(f.isFlag ? "（仅限 0 或 1）" : "")"
                    return
                }
                changes[f.key] = Int(n)
            }
        }
        guard !changes.isEmpty else {
            globalStatusMessage = "未检测到全局存档变更"
            return
        }
        do {
            try Rance10Bridge.writeGlobalSave(changes: changes)
            reloadGlobalSave()
            globalStatusMessage = "成功写入 \(changes.count) 项全局周回修改（已自动备份 SaveData，重启游戏后生效）"
        } catch {
            globalStatusMessage = "写入失败：\(error.localizedDescription)"
        }
    }
}
