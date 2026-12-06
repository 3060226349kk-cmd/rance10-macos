import AppKit
import Darwin
import Foundation

final class MacMenuBarController: NSObject, NSMenuItemValidation, NSMenuDelegate {
    static let shared = MacMenuBarController()

    private var appTitle: String { Rance10Paths.appDisplayName }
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
        if alicehub_macos_is_headless() {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.setActivationPolicy(.regular)
        }
        let mainMenu: NSMenu
        if let existing = NSApp.mainMenu, !existing.items.isEmpty {
            mainMenu = existing
        } else {
            let fallback = buildFallbackStandardMenus()
            NSApp.mainMenu = fallback
            mainMenu = fallback
        }

        // 1. Localize SDL's built-in Application & Window menus in Simplified Chinese
        for (idx, topItem) in mainMenu.items.enumerated() {
            guard let sub = topItem.submenu else { continue }
            if idx == 0 || topItem.title.isEmpty || topItem.title == "Rance10" || topItem.title == "xsystem4" || topItem.title == appTitle {
                topItem.title = appTitle
                sub.title = appTitle
                localizeStandardSubmenu(sub)
            } else if topItem.title == "Window" || topItem.title == "窗口" {
                topItem.title = "窗口"
                sub.title = "窗口"
                sub.delegate = self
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

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu.title == "窗口" || menu.title == "Window" || menu === NSApp.windowsMenu {
            localizeStandardSubmenu(menu)
        }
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
        winSub.delegate = self
        let minItem = makeItem("最小化", action: #selector(onMinimizeWindow(_:)), key: "m", mask: [.command, .option])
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
        let pasteItem = makeItem("粘贴", action: #selector(onPaste(_:)), key: "v")
        menu.addItem(pasteItem)
        menu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        top.submenu = menu
        return top
    }

    private func isSDLWindowFocused() -> Bool {
        guard let kw = NSApp.keyWindow else {
            return alicehub_macos_is_headless()
        }
        if let sdlCls = NSClassFromString("SDLWindow"), kw.isKind(of: sdlCls) {
            return true
        }
        return false
    }

    private func installKeyShortcutMonitorIfNeeded() {
        guard keyMonitor == nil else { return }
        // Physical virtual keycodes (immune to Chinese IME / CapsLock / fullscreen responder chain):
        // kVK_ANSI_F = 3, kVK_ANSI_V = 9, kVK_ANSI_E = 14, kVK_ANSI_0 = 29, kVK_ANSI_M = 46
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.isARepeat {
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            if flags == [.command, .control] && event.keyCode == 3 {
                self.onToggleFullscreen()
                return nil
            }
            if flags == [.command] && event.keyCode == 29 {
                self.onWindowFitDesktop()
                return nil
            }
            if flags == [.command] && event.keyCode == 46 {
                Rance10ModifierWindowController.shared.toggle()
                return nil
            }
            if flags == [.command, .shift] && event.keyCode == 14 {
                Rance10SaveEditorWindowController.shared.toggle()
                return nil
            }
            if flags == [.command] && event.keyCode == 9 && self.isSDLWindowFocused() {
                self.onPaste(nil)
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
            } else if sel == #selector(NSWindow.performMiniaturize(_:)) || sel == #selector(onMinimizeWindow(_:)) {
                item.title = "最小化"
                // Custom selector prevents macOS 26+ WindowMinimize system hotkey (233)
                // from forcing ⌘M back onto Minimize and stripping ⌘M from the Modifier menu.
                item.target = self
                item.action = #selector(onMinimizeWindow(_:))
                item.keyEquivalent = "m"
                item.keyEquivalentModifierMask = [.command, .option]
            } else if sel == #selector(NSWindow.performZoom(_:)) {
                item.title = "缩放窗口"
            } else if sel == #selector(NSWindow.toggleFullScreen(_:)) || raw.contains("Full Screen") || raw.contains("全屏幕") {
                // 「显示与缩放」菜单统一接管全屏幕 (⌃⌘F)，持续剥离窗口菜单里的重复项避免状态失步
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
        menu.addItem(makeItem("窗口尺寸：1920 × 1080（原版 1080p）", action: #selector(onWindow1080p)))
        menu.addItem(makeItem("窗口尺寸：铺满桌面可用区（16:9 自适应居中）", action: #selector(onWindowFitDesktop), key: "0", mask: [.command]))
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
        menu.addItem(.separator())
        menu.addItem(makeItem("快速重开回标题…", action: #selector(onRestartGame)))

        top.submenu = menu
        return top
    }

    private func buildSaveAndHelpMenu() -> NSMenuItem {
        let top = NSMenuItem(title: "存档与帮助", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "存档与帮助")

        menu.addItem(makeItem("打开存档与周回修改器…", action: #selector(onOpenSaveEditor), key: "E", mask: [.command, .shift]))
        menu.addItem(makeItem("在访达中打开存档文件夹", action: #selector(onOpenSaveFolder)))
        menu.addItem(makeItem("立即打包备份当前全部存档", action: #selector(onBackupSaves)))
        menu.addItem(.separator())
        menu.addItem(makeItem("从外部文件夹导入 PC 存档…", action: #selector(onImportExternalSaves)))
        menu.addItem(makeItem("导入全回想/全图鉴解锁存档…", action: #selector(onImportFullUnlockSaves)))
        menu.addItem(.separator())
        menu.addItem(makeItem("键盘与触控板操作说明…", action: #selector(onShowControlsHelp)))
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
        case #selector(onOpenSaveEditor):
            menuItem.title = Rance10SaveEditorWindowController.shared.isVisible ? "收起存档与周回修改器" : "打开存档与周回修改器…"
        case #selector(onToggleLockItem(_:)):
            let bit = Int32(menuItem.tag)
            menuItem.state = Rance10Bridge.isLockEnabled(bit) ? .on : .off
        case #selector(onTakeScreenshot):
            // Yield ⌘S to the Save Editor window's "写入存档 (⌘S)" shortcut when it is focused
            if Rance10SaveEditorWindowController.shared.isKeyWindow {
                return false
            }
        case #selector(onPaste(_:)):
            return NSPasteboard.general.string(forType: .string)?.isEmpty == false
        case #selector(onMinimizeWindow(_:)):
            return !alicehub_macos_is_headless() && (NSApp.keyWindow?.styleMask.contains(.miniaturizable) == true)
        default:
            break
        }
        return true
    }

    // MARK: - Actions

    @objc private func onMinimizeWindow(_ sender: Any?) {
        guard !alicehub_macos_is_headless() else { return }
        NSApp.keyWindow?.performMiniaturize(sender)
    }

    @objc private func onPaste(_ sender: Any?) {
        if !isSDLWindowFocused(),
           let responder = NSApp.keyWindow?.firstResponder,
           responder.responds(to: #selector(NSText.paste(_:))) {
            NSApp.sendAction(#selector(NSText.paste(_:)), to: responder, from: sender)
            return
        }
        if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty {
            alicehub_macos_paste_text(text)
        }
    }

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

    @objc private func onWindow1080p() {
        alicehub_macos_request_reset_window()
    }

    @objc private func onWindowFitDesktop() {
        alicehub_macos_request_fit_desktop()
    }

    @objc private func onSelectFontScale(_ sender: NSMenuItem) {
        Rance10Bridge.setUIScale(fontPct: sender.tag, scrollbarPct: Rance10Bridge.scrollbarScalePct)
    }

    @objc private func onSelectScrollScale(_ sender: NSMenuItem) {
        Rance10Bridge.setUIScale(fontPct: Rance10Bridge.fontScalePct, scrollbarPct: sender.tag)
    }

    @objc private func onToggleSupersampling() {
        Rance10Bridge.supersampling.toggle()
        guard !alicehub_macos_is_headless() else { return }
        let alert = NSAlert()
        alert.messageText = Rance10Bridge.supersampling ? "已开启 Retina 2× 高清文字超采样" : "已关闭 Retina 2× 高清文字超采样"
        alert.informativeText = "重新启动《\(appTitle)》后生效。"
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    @objc private func onToggleVsync() {
        alicehub_macos_set_vsync(!alicehub_macos_get_vsync())
    }

    @objc private func onTakeScreenshot() {
        alicehub_macos_request_screenshot { cPath, ok in
            guard !alicehub_macos_is_headless() else { return }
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
        guard !alicehub_macos_is_headless() else { return }
        let pics = Rance10Paths.screenshotDir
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
        Rance10SaveEditorWindowController.shared.toggle()
    }

    @objc private func onOpenSaveFolder() {
        guard !alicehub_macos_is_headless() else { return }
        Rance10Paths.ensureDirectories()
        NSWorkspace.shared.open(Rance10Paths.saveDir)
    }

    @objc private func onBackupSaves() {
        guard !alicehub_macos_is_headless() else {
            _ = try? Rance10Bridge.requireBackupIfSaveDataNonEmpty(reason: "manual")
            return
        }
        let alert = NSAlert()
        do {
            if let zip = try Rance10Bridge.requireBackupIfSaveDataNonEmpty(reason: "manual") {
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
        } catch {
            alert.alertStyle = .warning
            alert.messageText = "存档备份失败"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "确定")
            alert.runModal()
        }
    }

    private func relaunchApplicationImmediately() {
        savedata_set_skip_global_flush_on_exit(true)
        let bundleURL = Bundle.main.bundleURL
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-n", bundleURL.path]
        try? proc.run()
        Darwin._exit(0)
    }

    private func presentPostSaveImportAlert(title: String, detail: String) {
        guard !alicehub_macos_is_headless() else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "\(detail)\n\n为防止当前运行中的旧全局存档在退出时覆盖刚导入的文件，建议立即重启游戏生效。"
        alert.addButton(withTitle: "立即重启游戏生效")
        alert.addButton(withTitle: "稍后手动重启（本次退出不写回旧全局档）")
        if alert.runModal() == .alertFirstButtonReturn {
            relaunchApplicationImmediately()
        }
    }

    @objc private func onImportExternalSaves() {
        guard !alicehub_macos_is_headless() else { return }
        let panel = NSOpenPanel()
        panel.title = "选择要导入的《兰斯 10》SaveData 文件夹（或游戏上级目录）"
        panel.prompt = "导入存档"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let folder = panel.url else { return }

        do {
            let count = try Rance10Bridge.importExternalSaves(from: folder)
            presentPostSaveImportAlert(
                title: "导入完成（共导入 \(count) 个存档文件）",
                detail: "原有存档已自动备份至 Backups 文件夹。"
            )
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "导入存档提示"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "确定")
            alert.runModal()
        }
    }

    @objc private func onImportFullUnlockSaves() {
        if alicehub_macos_is_headless() {
            try? Rance10Bridge.applyFullUnlockSaves(includeProgressSlots: false, gameDirectory: gameDirectory)
            return
        }
        let confirm = NSAlert()
        confirm.messageText = "确认导入全回想与全图鉴解锁存档？"
        confirm.informativeText = "• 「仅导入全回想图鉴」：严格按白名单只写入 GlobalSave / Collection / CommonSystemData / AFCGMode / AFBGMMode 等 9 个全局鉴赏解锁文件，绝不改动您的进度存档槽及窗口/音量设置。\n• 「连同补丁预设存档槽一并导入」：额外从游戏补丁目录导入预设路线槽位与缩略图（仍排除 GameConfig / AFConfig 设置文件）。\n\n操作前均会强制将当前 SaveData 完整备份至 Backups 文件夹。"
        confirm.addButton(withTitle: "仅导入全回想图鉴（保留我的进度）")
        confirm.addButton(withTitle: "连同补丁预设存档槽一并导入")
        confirm.addButton(withTitle: "取消")
        let response = confirm.runModal()
        guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
        let includeSlots = (response == .alertSecondButtonReturn)

        do {
            try Rance10Bridge.applyFullUnlockSaves(includeProgressSlots: includeSlots, gameDirectory: gameDirectory)
            presentPostSaveImportAlert(
                title: includeSlots ? "全回想解锁及预设存档槽已导入" : "全回想与全图鉴解锁存档已安全导入",
                detail: "重启《\(appTitle)》后即可在鉴赏模式查看全部 CG、BGM、魔物图鉴与全卡牌收集。"
            )
        } catch {
            let result = NSAlert()
            result.alertStyle = .warning
            result.messageText = "导入失败"
            result.informativeText = error.localizedDescription
            result.addButton(withTitle: "好")
            result.runModal()
        }
    }

    @objc private func onShowControlsHelp() {
        guard !alicehub_macos_is_headless() else { return }
        let alert = NSAlert()
        alert.messageText = "《\(appTitle)》键盘与触控板操作说明"
        alert.informativeText = """
        【剧情对话与通用操作（对齐官方 Manual）】
        • 左键单击 / Enter / Space：推进对话、确认选项、跳过过场动画
        • 右键单击 / Esc / X：隐藏对话框 / 关闭子菜单返回
        • Z / ↑ / 触控板双指上滑：打开消息履历（Backlog）
        • 按住 Ctrl：既读消息高速快进
        • S 键：开始 / 停止强制快进
        • A 键：切换自动播放模式（Auto）
        • Home / PageUp (Fn+↑)：返回上一选项或上一场景
        • 输入框内 ⌘V / Delete：粘贴剪贴板文本 / 按完整汉字回删

        【macOS 专属增强快捷键】
        • ⌃⌘F / F11：进入或退出原生刘海避让全屏幕
        • ⌘0：窗口铺满桌面可用区（16:9 等比居中）
        • ⌘M：打开 / 收起局内实时修改面板（最小化窗口为 ⌥⌘M）
        • ⇧⌘E：打开离线存档与周回修改器
        • ⌘S / Option+S：保存无损游戏截图（修改器聚焦时 ⌘S 为写入存档）
        """
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    @objc private func onOpenManual() {
        let base = gameDirectory ?? URL(fileURLWithPath: Rance10Paths.defaultGameRoot, isDirectory: true)
        let manualIndex = base.appendingPathComponent("Manual/index.html")
        if FileManager.default.isReadableFile(atPath: manualIndex.path) {
            alicehub_macos_open_manual(manualIndex.path)
        } else if !alicehub_macos_is_headless() {
            let alert = NSAlert()
            alert.messageText = "未找到电子说明书"
            alert.informativeText = "未检测到文件：\(manualIndex.path)"
            alert.addButton(withTitle: "确定")
            alert.runModal()
        }
    }

    @objc private func onOpenEngineLog() {
        guard !alicehub_macos_is_headless() else { return }
        Rance10Paths.ensureDirectories()
        if FileManager.default.fileExists(atPath: Rance10Paths.engineLogFile.path) {
            NSWorkspace.shared.open(Rance10Paths.engineLogFile)
        } else {
            NSWorkspace.shared.open(Rance10Paths.logDir)
        }
    }

    @objc private func onChangeGameDir() {
        guard !alicehub_macos_is_headless() else { return }
        if let chosen = Rance10Paths.promptForGameDirectory() {
            gameDirectory = chosen
            let alert = NSAlert()
            alert.messageText = "已更新游戏资源目录"
            alert.informativeText = "新路径：\(chosen.path)\n重启应用后生效。"
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    @objc private func onRestartGame() {
        if alicehub_macos_is_headless() {
            modifier_api_restart_game()
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确定要快速重开并返回标题画面吗？"
        alert.informativeText = "当前未保存的游戏进度将会丢失。"
        alert.addButton(withTitle: "重开回标题")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            modifier_api_restart_game()
        }
    }
}
