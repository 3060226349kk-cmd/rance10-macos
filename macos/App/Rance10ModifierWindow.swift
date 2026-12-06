import AppKit
import Combine
import SwiftUI

final class Rance10ModifierWindowController {
    static let shared = Rance10ModifierWindowController()
    private var window: NSWindow?

    var isVisible: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized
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
        let rootView = Rance10ModifierRootView()
        let hosting = NSHostingController(rootView: rootView)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "兰斯 10 · 局内实时修改器与显示增强"
        win.contentViewController = hosting
        // assigning the controller shrinks the window to the view's minimum size
        win.setContentSize(NSSize(width: 720, height: 620))
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 620, height: 480)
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

private struct Rance10ModifierRootView: View {
    @State private var selectedTab = 0
    @State private var lockMask: Int32 = Rance10Bridge.lockMask
    @State private var liveState: [String: Any] = Rance10Bridge.liveState()
    @State private var customCheatCode = ""
    @State private var statusBanner: String?
    @State private var fontScale: Double = Double(Rance10Bridge.fontScalePct)
    @State private var scrollScale: Double = Double(Rance10Bridge.scrollbarScalePct)
    @State private var supersampling: Bool = Rance10Bridge.supersampling

    private let refreshTimer = Timer.publish(every: 0.6, on: .main, in: .common).autoconnect()

    private var inGame: Bool {
        (liveState["inGame"] as? Bool) == true
    }

    private var inBattle: Bool {
        (liveState["inBattle"] as? Bool) == true
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            TabView(selection: $selectedTab) {
                locksAndBattleTab
                    .tabItem { Text("实时锁定与战斗") }
                    .tag(0)
                statsEditTab
                    .tabItem { Text("资源·部队·四国·卡牌") }
                    .tag(1)
                cheatCodeTab
                    .tabItem { Text("作弊码注入") }
                    .tag(2)
                displayScaleTab
                    .tabItem { Text("字体与界面缩放") }
                    .tag(3)
            }
            .padding(14)
        }
        .onReceive(refreshTimer) { _ in
            refreshFromEngine()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(inGame ? Color.green : Color.orange)
                .frame(width: 9, height: 9)
            Text(inGame ? (inBattle ? "状态：战斗进行中（战斗指令可用）" : "状态：局内运行中") : "状态：标题界面或读档前（锁定项已就绪）")
                .font(.system(size: 13, weight: .medium))
            Spacer()
            if let banner = statusBanner {
                Text(banner)
                    .font(.system(size: 12))
                    .foregroundColor(.accentColor)
            }
            Button("立即刷新") {
                refreshFromEngine()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var locksAndBattleTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox(label: Text("实时状态锁定（自动持久化）").font(.headline)) {
                    VStack(alignment: .leading, spacing: 8) {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                            ForEach(Rance10Bridge.locks) { item in
                                Toggle(isOn: Binding(
                                    get: { (lockMask & item.bit) != 0 },
                                    set: { on in
                                        let next = on ? (lockMask | item.bit) : (lockMask & ~item.bit)
                                        Rance10Bridge.lockMask = next
                                        lockMask = next
                                        if on && item.bit == Rance10Bridge.treasure100Bit {
                                            Rance10Bridge.sendLiveAction(["perFindTreasure": 999, "treasureNotGetCount": 99, "rareLuck": 999])
                                        }
                                        showStatus("已更新锁定项：\(item.title)")
                                    }
                                )) {
                                    Text(item.title)
                                }
                            }
                        }
                        Divider().padding(.vertical, 4)
                        HStack {
                            if Rance10Bridge.isStreamerModeSupported(in: liveState) {
                                let streamerOn = Rance10Bridge.streamerModeEnabled(in: liveState)
                                Button(streamerOn ? "主播模式：当前开启（点击关闭）" : "主播模式：当前关闭（点击开启）") {
                                    Rance10Bridge.setStreamerMode(!streamerOn)
                                    refreshFromEngine()
                                    showStatus(!streamerOn ? "已开启主播模式" : "已关闭主播模式")
                                }
                            }
                            Spacer()
                            Button("清空全部锁定") {
                                let keepStreamer = lockMask & Rance10Bridge.streamerModeBit
                                Rance10Bridge.lockMask = keepStreamer
                                lockMask = keepStreamer
                                showStatus("已关闭全部实时锁定")
                            }
                        }
                    }
                    .padding(8)
                }

                GroupBox(label: Text("战斗瞬时指令（需在战斗画面中点击）").font(.headline)) {
                    VStack(alignment: .leading, spacing: 10) {
                        if !inBattle {
                            Text("提示：进入战斗回合后，下方瞬时战斗按钮会自动解锁。")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                            Button("敌方 HP 设为 1") {
                                Rance10Bridge.sendLiveAction(["killEnemy": true])
                                showStatus("已将敌方 HP 设为 1")
                            }.disabled(!inBattle)

                            Button("敌方攻防清零") {
                                Rance10Bridge.sendLiveAction(["weakenEnemy": true])
                                showStatus("已清零敌方攻防")
                            }.disabled(!inBattle)

                            Button("我方生命回满") {
                                Rance10Bridge.sendLiveAction(["refillPartyHp": true])
                                showStatus("已回满我方生命")
                            }.disabled(!inBattle)

                            Button("AP 99 · 连击 999 · 回合 1") {
                                Rance10Bridge.sendLiveAction(["battleAp": 99, "battleCombo": 999, "battleRound": 1])
                                showStatus("已设置 AP 99 / 连击 999 / 回合 1")
                            }.disabled(!inBattle)

                            Button("全员蓄力并重置技能") {
                                Rance10Bridge.sendLiveAction(["cureAndBoostLeaders": true])
                                showStatus("已重置技能并蓄力")
                            }.disabled(!inBattle)

                            Button("本战 100% 宝箱掉落") {
                                Rance10Bridge.lockMask |= Rance10Bridge.treasure100Bit
                                lockMask = Rance10Bridge.lockMask
                                Rance10Bridge.sendLiveAction(["perFindTreasure": 999, "treasureNotGetCount": 99, "rareLuck": 999])
                                showStatus("已开启 100% 宝箱掉落")
                            }
                        }
                        Rance10FieldSectionEditor(
                            title: "战斗回合数值微调",
                            fields: Rance10Bridge.battleFields,
                            liveState: liveState,
                            enabled: inBattle
                        ) { msg in showStatus(msg) }
                    }
                    .padding(8)
                }
            }
        }
    }

    private var statsEditTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !inGame {
                    Text("请先进入游戏存档后再提交实时数值修改（离线修改存档可使用菜单栏「存档与帮助 → 存档与卡片修改器」）。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                HStack {
                    Button("一键全卡牌叠满 99 + 攻防 +999 + 全角色五星满经验") {
                        Rance10Bridge.sendLiveAction([
                            "setCardCount": 99,
                            "cardAtkBonus": 999,
                            "cardHpBonus": 999,
                            "setCharStar": 5,
                            "setCharExp": 999_999,
                        ])
                        showStatus("已提交全卡牌与全角色满强化")
                    }
                    .disabled(!inGame)
                    Spacer()
                }
                Rance10FieldSectionEditor(title: "资源与回合", fields: Rance10Bridge.resourceFields, liveState: liveState, enabled: inGame) { showStatus($0) }
                Rance10FieldSectionEditor(title: "部队与属性加成", fields: Rance10Bridge.partyFields, liveState: liveState, enabled: inGame) { showStatus($0) }
                Rance10FieldSectionEditor(title: "四国兵力与人口", fields: Rance10Bridge.worldFields, liveState: liveState, enabled: inGame) { showStatus($0) }
                Rance10FieldSectionEditor(title: "全卡牌与角色批量修改", fields: Rance10Bridge.cardFields, liveState: liveState, enabled: inGame) { showStatus($0) }
            }
        }
    }

    private var cheatCodeTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupBox(label: Text("输入自定义作弊码").font(.headline)) {
                HStack(spacing: 10) {
                    TextField("例如：whosyourdaddy / Lv42 兰斯卡牌追加", text: $customCheatCode)
                        .textFieldStyle(.roundedBorder)
                    Button("发送作弊码") {
                        if Rance10Bridge.sendCheatCode(customCheatCode) {
                            showStatus("已发送作弊码：\(customCheatCode)")
                        }
                    }
                    .disabled(customCheatCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(8)
            }

            GroupBox(label: Text("内置预设作弊码（点击即发送）").font(.headline)) {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                        ForEach(Rance10Bridge.cheatPresets, id: \.code) { item in
                            Button {
                                _ = Rance10Bridge.sendCheatCode(item.code)
                                showStatus("已执行：\(item.desc)")
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.desc)
                                            .font(.system(size: 13, weight: .medium))
                                        Text(item.code)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(6)
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .padding(8)
                }
            }
        }
    }

    private var displayScaleTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            GroupBox(label: Text("PartsEngine 界面无损缩放").font(.headline)) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("界面字体大小缩放")
                            Spacer()
                            Text("\(Int(fontScale))%")
                                .font(.system(.body, design: .monospaced))
                        }
                        Slider(value: $fontScale, in: 75...160, step: 5) { editing in
                            if !editing {
                                applyScales()
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("列表滚动条加宽比例")
                            Spacer()
                            Text("\(Int(scrollScale))%")
                                .font(.system(.body, design: .monospaced))
                        }
                        Slider(value: $scrollScale, in: 100...300, step: 10) { editing in
                            if !editing {
                                applyScales()
                            }
                        }
                    }

                    HStack {
                        Button("应用当前缩放") {
                            applyScales()
                        }
                        Button("恢复默认 (100% / 100%)") {
                            fontScale = 100
                            scrollScale = 100
                            applyScales()
                        }
                        Spacer()
                    }

                    Divider()

                    Toggle(isOn: Binding(
                        get: { supersampling },
                        set: { on in
                            supersampling = on
                            Rance10Bridge.supersampling = on
                            showStatus(on ? "已开启 Retina 2× 超采样（重启生效）" : "已关闭 Retina 2× 超采样（重启生效）")
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Retina 2× 高清文字超采样（重启后生效）")
                                .font(.system(size: 13, weight: .medium))
                            Text("以 3840×2160 内部密度光栅化苹方文字与 UI 图层，适配 Liquid Retina XDR 显示屏。")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(10)
            }
            Spacer()
        }
    }

    private func applyScales() {
        Rance10Bridge.setUIScale(fontPct: Int(fontScale), scrollbarPct: Int(scrollScale))
        showStatus("已设置字体 \(Int(fontScale))% · 滚动条 \(Int(scrollScale))%")
    }

    private func refreshFromEngine() {
        lockMask = Rance10Bridge.lockMask
        liveState = Rance10Bridge.liveState()
    }

    private func showStatus(_ msg: String) {
        statusBanner = msg
    }
}

private struct Rance10FieldSectionEditor: View {
    let title: String
    let fields: [Rance10FieldSpec]
    let liveState: [String: Any]
    let enabled: Bool
    let onSubmitted: (String) -> Void

    @State private var drafts: [String: String] = [:]

    var body: some View {
        GroupBox(label: Text(title).font(.headline)) {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(fields) { field in
                        HStack {
                            Text(field.label)
                                .font(.system(size: 12))
                            Spacer()
                            TextField(
                                currentString(for: field.key),
                                text: Binding(
                                    get: { drafts[field.key] ?? currentString(for: field.key) },
                                    set: { drafts[field.key] = $0 }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 110)
                        }
                    }
                }
                HStack {
                    Button("从游戏同步当前值") {
                        drafts.removeAll()
                    }
                    Button("应用本组修改") {
                        submitChanges()
                    }
                    .disabled(!enabled)
                    Spacer()
                }
            }
            .padding(8)
        }
    }

    private func currentString(for key: String) -> String {
        if let v = Rance10Bridge.intValue(liveState[key]) {
            return String(v)
        }
        return ""
    }

    private func submitChanges() {
        var payload: [String: Int] = [:]
        for field in fields {
            guard let raw = drafts[field.key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  let num = Int(raw) else { continue }
            if num != Rance10Bridge.intValue(liveState[field.key]) {
                payload[field.key] = num
            }
        }
        guard !payload.isEmpty else {
            onSubmitted("未检测到数值变更")
            return
        }
        Rance10Bridge.sendLiveAction(payload)
        drafts.removeAll()
        onSubmitted("已提交 \(payload.count) 项修改至引擎")
    }
}
