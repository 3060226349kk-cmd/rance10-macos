import AppKit
import SwiftUI

final class Rance10SaveEditorWindowController {
    static let shared = Rance10SaveEditorWindowController()
    private var window: NSWindow?

    func toggle() {
        if let existing = window, existing.isVisible && existing.isKeyWindow {
            existing.orderOut(nil)
            for w in NSApp.windows where w !== existing && w.isVisible {
                w.makeKeyAndOrderFront(nil)
                break
            }
        } else {
            show()
        }
    }

    func show() {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let hosting = NSHostingController(rootView: Rance10SaveEditorRootView())
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "兰斯 10 · 存档与卡片修改器"
        win.contentViewController = hosting
        // assigning the controller shrinks the window to the view's minimum size
        win.setContentSize(NSSize(width: 780, height: 600))
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 660, height: 460)
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }
}

private struct Rance10SaveEditorRootView: View {
    @State private var saves: [URL] = []
    @State private var selectedSave: URL?
    @State private var searchQuery = ""
    @State private var originalValues: [String: Int] = [:]
    @State private var draftValues: [String: String] = [:]
    @State private var sortedKeys: [String] = []
    @State private var statusMessage: String?
    @State private var loadError: String?

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 210, maxWidth: 260)
            detailPane
                .frame(minWidth: 440)
        }
        .onAppear(perform: reloadSaveList)
    }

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
                    Text("当前暂无 LocalSave 进度存档。")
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
                        loadSave(u)
                    }
                }
            }

            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Button("在访达中打开存档目录") {
                    NSWorkspace.shared.open(Rance10Paths.saveDir)
                }
                Button("立即打包备份全部存档") {
                    if let zip = Rance10Bridge.createSaveBackup(reason: "save_editor") {
                        statusMessage = "已备份至：\(zip.lastPathComponent)"
                    } else {
                        statusMessage = "暂无可备份存档文件"
                    }
                }
            }
            .padding(12)
        }
    }

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let saveURL = selectedSave {
                HStack {
                    Text("正在编辑：\(saveURL.lastPathComponent)")
                        .font(.headline)
                    Spacer()
                    TextField("搜索字段（如：卡牌 / 食券 / 兵力）", text: $searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }

                HStack(spacing: 10) {
                    Button("快捷预设：全卡牌叠满 99 + 角色五星") {
                        draftValues["setCardCount"] = "99"
                        draftValues["cardAtkBonus"] = "999"
                        draftValues["cardHpBonus"] = "999"
                        draftValues["setCharStar"] = "5"
                        draftValues["setCharExp"] = "999999"
                        statusMessage = "已填入卡牌与角色强化预设，点击「写入存档」生效"
                    }
                    Button("快捷预设：食券/勋章/打火机 999") {
                        draftValues["foodTicket"] = "999"
                        draftValues["honor"] = "999"
                        draftValues["friendPoint"] = "999"
                        draftValues["hannyZippo"] = "999"
                        statusMessage = "已填入资源预设，点击「写入存档」生效"
                    }
                    Spacer()
                    Button("写入存档（自动备份 .mod.bak）") {
                        saveChanges(to: saveURL)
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
                            ForEach(filteredKeys, id: \.self) { key in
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
                                    .frame(width: 140)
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
                    Text("请在左侧选择一个 LocalSaveN.asd 进度存档进行编辑")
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

    private var filteredKeys: [String] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sortedKeys }
        return sortedKeys.filter { key in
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
            loadSave(u)
        }
    }

    private func loadSave(_ url: URL) {
        let summary = Rance10Bridge.readLocalSaveSummary(url)
        guard (summary["valid"] as? Bool) == true else {
            loadError = "无法解析该存档文件：\(summary["error"] as? String ?? "未知格式错误")"
            return
        }
        var orig: [String: Int] = [:]
        for key in Rance10Bridge.writableSaveKeys {
            if let v = Rance10Bridge.intValue(summary[key]) {
                orig[key] = v
            }
        }
        // Batch-only write keys default to 0 if not present in read summary
        for batchKey in ["setCardCount", "addCardCount", "setCharStar", "setCharExp"] where orig[batchKey] == nil {
            orig[batchKey] = 0
        }
        let keys = orig.keys.sorted { a, b in
            let la = Rance10Bridge.saveFieldLabels[a] ?? a
            let lb = Rance10Bridge.saveFieldLabels[b] ?? b
            return la.localizedStandardCompare(lb) == .orderedAscending
        }
        originalValues = orig
        draftValues = orig.mapValues(String.init)
        sortedKeys = keys
        loadError = nil
    }

    private func saveChanges(to url: URL) {
        var changes: [String: Int] = [:]
        for key in sortedKeys {
            guard let raw = draftValues[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else { continue }
            guard let val = Int(raw) else {
                statusMessage = "字段「\(Rance10Bridge.saveFieldLabels[key] ?? key)」不是有效整数"
                return
            }
            if val != originalValues[key] {
                changes[key] = val
            }
        }
        guard !changes.isEmpty else {
            statusMessage = "没有修改任何数值"
            return
        }
        do {
            try Rance10Bridge.writeLocalSave(url, changes: changes)
            loadSave(url)
            statusMessage = "成功写入 \(changes.count) 项修改（原文件已备份为 \(url.lastPathComponent).mod.bak）"
        } catch {
            statusMessage = "保存失败：\(error.localizedDescription)"
        }
    }
}
