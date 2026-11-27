import AppKit
import Foundation

final class MacMenuBarController: NSObject, NSMenuItemValidation {
    static let shared = MacMenuBarController()

    private let appTitle = "兰斯10"
    private(set) var gameDirectory: URL?

    private var keyMonitor: Any?

    func configure(gameDirectory: URL) {
        self.gameDirectory = gameDirectory
    }

    func installMenuBar() {
        if Thread.isMainThread {
            applyMenuBarOnMainThread()
        } else {
            DispatchQueue.main.async {
                self.applyMenuBarOnMainThread()
            }
        }
    }

    private func applyMenuBarOnMainThread() {
        NSApp.setActivationPolicy(.regular)
        let mainMenu: NSMenu
        if let existing = NSApp.mainMenu {
            mainMenu = existing
        } else {
            let fallback = buildFallbackStandardMenus()
            NSApp.mainMenu = fallback
            mainMenu = fallback
        }

        // 1. Localize SDL's built-in Application & Window menus in Simplified Chinese
        for topItem in mainMenu.items {
            guard let sub = topItem.submenu else { continue }
            if topItem.title.isEmpty || topItem.title == "Rance10" || topItem.title == "xsystem4" || topItem.title == appTitle {
                topItem.title = appTitle
                sub.title = appTitle
                localizeStandardSubmenu(sub)
            } else if topItem.title == "Window" || topItem.title == "窗口" {
                topItem.title = "窗口"
                sub.title = "窗口"
                localizeStandardSubmenu(sub)
            }
        }

        // Remove previously installed custom menus if re-applied
        for title in ["编辑", "显示与缩放", "修改器", "存档与帮助"] {
            if let idx = mainMenu.items.firstIndex(where: { $0.title == title }) {
                mainMenu.removeItem(at: idx)
            }
        }

        let insertIndex = min(1, mainMenu.items.count)
        mainMenu.insertItem(buildEditMenu(), at: insertIndex)
        mainMenu.insertItem(buildDisplayMenu(), at: insertIndex + 1)
        mainMenu.insertItem(buildModifierMenu(), at: insertIndex + 2)
        mainMenu.addItem(buildSaveAndHelpMenu())

        installKeyShortcutMonitorIfNeeded()
    }

    private func buildFallbackStandardMenus() -> NSMenu {
        let bar = NSMenu()

        let appTop = NSMenuItem(title: appTitle, action: nil, keyEquivalent: "")
        let appSub = NSMenu(title: appTitle)
        appSub.addItem(withTitle: "关于 \(appTitle)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appSub.addItem(.separator())
        appSub.addItem(withTitle: "隐藏 \(appTitle)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appSub.addItem(hideOthers)
        appSub.addItem(withTitle: "全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appSub.addItem(.separator())
        appSub.addItem(withTitle: "退出 \(appTitle)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appTop.submenu = appSub
        bar.addItem(appTop)

        let winTop = NSMenuItem(title: "窗口", action: nil, keyEquivalent: "")
        let winSub = NSMenu(title: "窗口")
        let minItem = NSMenuItem(title: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        minItem.keyEquivalentModifierMask = [.command, .option]
        winSub.addItem(minItem)
        winSub.addItem(withTitle: "缩放窗口", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        winSub.addItem(withTitle: "前置全部窗口", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        winTop.submenu = winSub
        bar.addItem(winTop)
        NSApp.windowsMenu = winSub

        return bar
    }

    private func buildEditMenu() -> NSMenuItem {
        let top = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "编辑")
        menu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(redo)
        menu.addItem(.separator())
        menu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        top.submenu = menu
        return top
    }

    private func installKeyShortcutMonitorIfNeeded() {
        guard keyMonitor == nil else { return }
        // Physical virtual keycodes (immune to Chinese IME / CapsLock / fullscreen responder chain):
        // kVK_ANSI_M = 46, kVK_ANSI_E = 14
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.isARepeat {
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            if flags == [.command] && event.keyCode == 46 {
                Rance10ModifierWindowController.shared.toggle()
                return nil
            }
            if flags == [.command, .shift] && event.keyCode == 14 {
                Rance10SaveEditorWindowController.shared.toggle()
                return nil
            }
            return event
        }
    }

    private func localizeStandardSubmenu(_ sub: NSMenu) {
        var toRemove: [NSMenuItem] = []

        for item in sub.items {
            let sel = item.action
            let raw = item.title
            if sel == #selector(NSApplication.orderFrontStandardAboutPanel(_:)) {
                item.title = "关于 \(appTitle)"
            } else if sel == #selector(NSApplication.hide(_:)) {
                item.title = "隐藏 \(appTitle)"
            } else if sel == #selector(NSApplication.hideOtherApplications(_:)) {
                item.title = "隐藏其他"
            } else if sel == #selector(NSApplication.unhideAllApplications(_:)) {
                item.title = "全部显示"
            } else if sel == #selector(NSApplication.terminate(_:)) {
                item.title = "退出 \(appTitle)"
            } else if sel == #selector(NSWindow.performClose(_:)) {
                item.title = "关闭窗口"
            } else if sel == #selector(NSWindow.performMiniaturize(_:)) {
                item.title = "最小化"
                // Free ⌘M for the live modifier panel; move window minimize to ⌥⌘M
                item.keyEquivalent = "m"
                item.keyEquivalentModifierMask = [.command, .option]
            } else if sel == #selector(NSWindow.performZoom(_:)) {
                item.title = "缩放窗口"
            } else if sel == #selector(NSWindow.toggleFullScreen(_:)) {
                // 「显示与缩放」菜单统一接管全屏幕 (⌃⌘F)，移除 SDL 窗口菜单里的重复项避免状态失步
                toRemove.append(item)
            } else if raw == "Services" {
                item.title = "服务"
            } else if raw == "Close All" {
                item.title = "全部关闭"
            } else if raw == "Bring All to Front" {
                item.title = "前置全部窗口"
            } else if raw == "Preferences…" || raw == "Settings…" {
                toRemove.append(item)
            }
        }

        for dead in toRemove {
            let idx = sub.index(of: dead)
            if idx >= 0 {
                sub.removeItem(at: idx)
                if idx > 0 && idx - 1 < sub.items.count && sub.items[idx - 1].isSeparatorItem &&
                   (idx >= sub.items.count || sub.items[idx].isSeparatorItem) {
                    sub.removeItem(at: idx - 1)
                }
            }
        }
    }

    // MARK: - Custom Menus

    private func buildDisplayMenu() -> NSMenuItem {
        let top = NSMenuItem(title: "显示与缩放", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "显示与缩放")

        menu.addItem(makeItem("切换全屏幕", action: #selector(onToggleFullscreen), key: "f", mask: [.command, .control]))
        menu.addItem(.separator())

        menu.addItem(makeItem("窗口尺寸：960 × 540（Retina 下物理 1080p 点对点）", action: #selector(onWindow540p)))
        menu.addItem(makeItem("窗口尺寸：1280 × 720 (720p)", action: #selector(onWindow720p)))
        menu.addItem(makeItem("窗口尺寸：1600 × 900 (900p)", action: #selector(onWindow900p)))
        menu.addItem(makeItem("窗口尺寸：铺满桌面可用区（16:9 自适应居中）", action: #selector(onWindowReset), key: "0", mask: [.command]))
        menu.addItem(.separator())

        let fontSubItem = NSMenuItem(title: "界面字体大小缩放", action: nil, keyEquivalent: "")
        let fontMenu = NSMenu(title: "界面字体大小缩放")
        for pct in [85, 100, 115, 130, 145, 160] {
            let label = pct == 100 ? "100%（原版默认）" : "\(pct)%"
            let it = makeItem(label, action: #selector(onSelectFontScale(_:)))
            it.tag = pct
            fontMenu.addItem(it)
        }
        fontSubItem.submenu = fontMenu
        menu.addItem(fontSubItem)

        let scrollSubItem = NSMenuItem(title: "滚动条加宽缩放", action: nil, keyEquivalent: "")
        let scrollMenu = NSMenu(title: "滚动条加宽缩放")
        for pct in [100, 150, 200, 250] {
            let label = pct == 100 ? "100%（原版默认）" : "\(pct)%"
            let it = makeItem(label, action: #selector(onSelectScrollScale(_:)))
            it.tag = pct
            scrollMenu.addItem(it)
        }
        scrollSubItem.submenu = scrollMenu
        menu.addItem(scrollSubItem)

        menu.addItem(makeItem("Retina 高清文字超采样（2× 渲染，重启生效）", action: #selector(onToggleSupersampling)))
        let maxFPS = NSScreen.main?.maximumFramesPerSecond ?? 60
        let vsyncLabel = maxFPS > 60 ? "垂直同步 (VSync · 锁稳 60FPS)" : "垂直同步 (VSync 60Hz)"
        menu.addItem(makeItem(vsyncLabel, action: #selector(onToggleVsync)))
        menu.addItem(.separator())
        menu.addItem(makeItem("保存无损游戏截图", action: #selector(onTakeScreenshot), key: "s", mask: [.command]))
        menu.addItem(makeItem("打开截图保存文件夹", action: #selector(onOpenScreenshotFolder)))

        top.submenu = menu
        return top
    }

    private func buildModifierMenu() -> NSMenuItem {
        let top = NSMenuItem(title: "修改器", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "修改器")

        menu.addItem(makeItem("打开局内实时修改面板…", action: #selector(onOpenModifierPanel), key: "m", mask: [.command]))
        menu.addItem(.separator())

        for lock in Rance10Bridge.locks {
            let it = makeItem(lock.title, action: #selector(onToggleLockItem(_:)))
            it.tag = Int(lock.bit)
            menu.addItem(it)
        }

        menu.addItem(.separator())
        menu.addItem(makeItem("一键清零所有实时锁定", action: #selector(onClearAllLocks)))

        top.submenu = menu
        return top
    }

    private func buildSaveAndHelpMenu() -> NSMenuItem {
        let top = NSMenuItem(title: "存档与帮助", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "存档与帮助")

        menu.addItem(makeItem("打开存档与卡片修改器…", action: #selector(onOpenSaveEditor), key: "E", mask: [.command, .shift]))
        menu.addItem(makeItem("在访达中打开存档文件夹", action: #selector(onOpenSaveFolder)))
        menu.addItem(makeItem("立即打包备份当前全部存档", action: #selector(onBackupSaves)))
        menu.addItem(.separator())
        menu.addItem(makeItem("从外部文件夹导入 PC 存档…", action: #selector(onImportExternalSaves)))
        menu.addItem(makeItem("导入全回想/全图鉴解锁存档…", action: #selector(onImportFullUnlockSaves)))
        menu.addItem(.separator())
        menu.addItem(makeItem("打开《兰斯 10》中文电子说明书", action: #selector(onOpenManual)))
        menu.addItem(makeItem("查看引擎运行日志 (engine.log)", action: #selector(onOpenEngineLog)))
        menu.addItem(makeItem("重新指定游戏资源目录…", action: #selector(onChangeGameDir)))

        top.submenu = menu
        return top
    }

    private func makeItem(_ title: String, action: Selector, key: String = "", mask: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty {
            item.keyEquivalentModifierMask = mask
        }
        item.target = self
        return item
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(onToggleFullscreen):
            menuItem.title = alicehub_macos_is_fullscreen() ? "退出全屏幕" : "进入全屏幕"
        case #selector(onSelectFontScale(_:)):
            menuItem.state = (Rance10Bridge.fontScalePct == menuItem.tag) ? .on : .off
        case #selector(onSelectScrollScale(_:)):
            menuItem.state = (Rance10Bridge.scrollbarScalePct == menuItem.tag) ? .on : .off
        case #selector(onToggleSupersampling):
            menuItem.state = Rance10Bridge.supersampling ? .on : .off
        case #selector(onToggleVsync):
            menuItem.state = alicehub_macos_get_vsync() ? .on : .off
        case #selector(onOpenModifierPanel):
            menuItem.title = Rance10ModifierWindowController.shared.isVisible ? "收起局内实时修改面板" : "打开局内实时修改面板…"
        case #selector(onToggleLockItem(_:)):
            let bit = Int32(menuItem.tag)
            menuItem.state = Rance10Bridge.isLockEnabled(bit) ? .on : .off
        default:
            break
        }
        return true
    }

    // MARK: - Actions

    @objc private func onToggleFullscreen() {
        alicehub_macos_request_toggle_fullscreen()
    }

    @objc private func onWindow540p() {
        alicehub_macos_request_window_size(960, 540)
    }

    @objc private func onWindow720p() {
        alicehub_macos_request_window_size(1280, 720)
    }

    @objc private func onWindow900p() {
        alicehub_macos_request_window_size(1600, 900)
    }

    @objc private func onWindowReset() {
        alicehub_macos_request_reset_window()
    }

    @objc private func onSelectFontScale(_ sender: NSMenuItem) {
        Rance10Bridge.setUIScale(fontPct: sender.tag, scrollbarPct: Rance10Bridge.scrollbarScalePct)
    }

    @objc private func onSelectScrollScale(_ sender: NSMenuItem) {
        Rance10Bridge.setUIScale(fontPct: Rance10Bridge.fontScalePct, scrollbarPct: sender.tag)
    }

    @objc private func onToggleSupersampling() {
        Rance10Bridge.supersampling.toggle()
        let alert = NSAlert()
        alert.messageText = Rance10Bridge.supersampling ? "已开启 Retina 2× 高清文字超采样" : "已关闭 Retina 2× 高清文字超采样"
        alert.informativeText = "重新启动《兰斯 10》后生效。"
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    @objc private func onToggleVsync() {
        alicehub_macos_set_vsync(!alicehub_macos_get_vsync())
    }

    @objc private func onTakeScreenshot() {
        alicehub_macos_request_screenshot { cPath, ok in
            let path = cPath.map { String(cString: $0) } ?? ""
            let alert = NSAlert()
            alert.messageText = ok ? "游戏截图已保存" : "保存截图失败"
            alert.informativeText = path
            alert.addButton(withTitle: "好")
            if ok && !path.isEmpty {
                alert.addButton(withTitle: "在访达中显示")
            }
            if alert.runModal() == .alertSecondButtonReturn && !path.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        }
    }

    @objc private func onOpenScreenshotFolder() {
        let pics = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("兰斯10截图", isDirectory: true)
        try? FileManager.default.createDirectory(at: pics, withIntermediateDirectories: true)
        NSWorkspace.shared.open(pics)
    }

    @objc private func onOpenModifierPanel() {
        Rance10ModifierWindowController.shared.toggle()
    }

    @objc private func onToggleLockItem(_ sender: NSMenuItem) {
        let bit = Int32(sender.tag)
        Rance10Bridge.toggleLockBit(bit)
        if Rance10Bridge.isLockEnabled(bit) && bit == Rance10Bridge.treasure100Bit {
            Rance10Bridge.sendLiveAction(["perFindTreasure": 999, "treasureNotGetCount": 99, "rareLuck": 999])
        }
    }

    @objc private func onClearAllLocks() {
        let keepStreamer = Rance10Bridge.lockMask & Rance10Bridge.streamerModeBit
        Rance10Bridge.lockMask = keepStreamer
    }

    @objc private func onOpenSaveEditor() {
        Rance10SaveEditorWindowController.shared.show()
    }

    @objc private func onOpenSaveFolder() {
        Rance10Paths.ensureDirectories()
        NSWorkspace.shared.open(Rance10Paths.saveDir)
    }

    @objc private func onBackupSaves() {
        let alert = NSAlert()
        if let zip = Rance10Bridge.createSaveBackup(reason: "manual") {
            alert.messageText = "存档备份成功"
            alert.informativeText = "已打包保存至：\n\(zip.path)"
            alert.addButton(withTitle: "好")
            alert.addButton(withTitle: "在访达中显示")
            if alert.runModal() == .alertSecondButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([zip])
            }
        } else {
            alert.messageText = "暂无可备份存档"
            alert.informativeText = "存档目录中目前还没有存档文件。"
            alert.addButton(withTitle: "确定")
            alert.runModal()
        }
    }

    @objc private func onImportExternalSaves() {
        let panel = NSOpenPanel()
        panel.title = "选择要导入的《兰斯 10》SaveData 文件夹"
        panel.prompt = "导入存档"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let folder = panel.url else { return }

        let alert = NSAlert()
        do {
            let count = try Rance10Bridge.importExternalSaves(from: folder)
            alert.messageText = "导入完成（共导入 \(count) 个存档文件）"
            alert.informativeText = "原有存档已自动备份至 Backups 文件夹。您可以在游戏内直接读取新存档。"
        } catch {
            alert.alertStyle = .warning
            alert.messageText = "导入存档失败"
            alert.informativeText = error.localizedDescription
        }
        alert.addButton(withTitle: "确定")
        alert.runModal()
    }

    @objc private func onImportFullUnlockSaves() {
        let confirm = NSAlert()
        confirm.messageText = "确认导入全回想与全图鉴解锁存档？"
        confirm.informativeText = "• 「仅导入全回想图鉴」：只写入 GlobalSave / Collection / AFCGMode / AFBGMMode 等全局鉴赏解锁文件，绝不改动您的 LocalSaveN.asd 进度存档。\n• 「连同补丁预设存档槽一并导入」：额外写入补丁附带的路线节点存档槽（可能覆盖同编号槽位）。\n\n操作前均会自动将当前 SaveData 完整备份至 Backups 文件夹。建议在标题界面执行并重启游戏生效。"
        confirm.addButton(withTitle: "仅导入全回想图鉴（保留我的进度）")
        confirm.addButton(withTitle: "连同补丁预设存档槽一并导入")
        confirm.addButton(withTitle: "取消")
        let response = confirm.runModal()
        guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
        let includeSlots = (response == .alertSecondButtonReturn)

        let result = NSAlert()
        do {
            try Rance10Bridge.applyFullUnlockSaves(includeProgressSlots: includeSlots)
            result.messageText = includeSlots ? "全回想解锁及预设存档槽已导入" : "全回想与全图鉴解锁存档已安全导入"
            result.informativeText = "重启《兰斯 10》后即可在鉴赏模式查看全部 CG、BGM 与图鉴。"
        } catch {
            result.alertStyle = .warning
            result.messageText = "导入失败"
            result.informativeText = error.localizedDescription
        }
        result.addButton(withTitle: "好")
        result.runModal()
    }

    @objc private func onOpenManual() {
        let base = gameDirectory ?? URL(fileURLWithPath: Rance10Paths.defaultGameRoot, isDirectory: true)
        let manualIndex = base.appendingPathComponent("Manual/index.html")
        if FileManager.default.isReadableFile(atPath: manualIndex.path) {
            NSWorkspace.shared.open(manualIndex)
        } else {
            let alert = NSAlert()
            alert.messageText = "未找到电子说明书"
            alert.informativeText = "未检测到文件：\(manualIndex.path)"
            alert.addButton(withTitle: "确定")
            alert.runModal()
        }
    }

    @objc private func onOpenEngineLog() {
        Rance10Paths.ensureDirectories()
        if FileManager.default.fileExists(atPath: Rance10Paths.engineLogFile.path) {
            NSWorkspace.shared.open(Rance10Paths.engineLogFile)
        } else {
            NSWorkspace.shared.open(Rance10Paths.logDir)
        }
    }

    @objc private func onChangeGameDir() {
        if let chosen = Rance10Paths.promptForGameDirectory() {
            gameDirectory = chosen
            let alert = NSAlert()
            alert.messageText = "已更新游戏资源目录"
            alert.informativeText = "新路径：\(chosen.path)\n重启应用后生效。"
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }
}
