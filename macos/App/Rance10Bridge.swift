import AppKit
import Foundation

struct Rance10LockItem: Identifiable {
    let bit: Int32
    let title: String
    var id: Int32 { bit }
}

struct Rance10FieldSpec: Identifiable {
    let key: String
    let label: String
    var id: String { key }
}

struct Rance10GlobalFieldSpec: Identifiable {
    let key: String
    let label: String
    let maxDefault: Double
    var requiredSource: String? = nil
    var isBatch: Bool = false
    var isDecimal: Bool = false
    var isFlag: Bool = false
    var id: String { key }
}

enum Rance10Paths {
    static let defaultGameRoot = NSString(string: "~/Projects/Gal/Rance/Rance10_CN").expandingTildeInPath
    private static let gameDirDefaultsKey = "Rance10GameDirectory"

    static var appDisplayName: String {
        if let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !name.isEmpty {
            return name
        }
        if let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String, !name.isEmpty {
            return name
        }
        return "兰斯10"
    }

    static var isIsolatedTestMode: Bool {
        if let override = ProcessInfo.processInfo.environment["RANCE10_HOME"], !override.isEmpty {
            return true
        }
        return alicehub_macos_is_headless()
    }

    static var appSupportRoot: URL {
        if let override = ProcessInfo.processInfo.environment["RANCE10_HOME"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Rance10", isDirectory: true)
    }

    static var saveDir: URL {
        appSupportRoot.appendingPathComponent("SaveData", isDirectory: true)
    }

    static var backupDir: URL {
        appSupportRoot.appendingPathComponent("Backups", isDirectory: true)
    }

    static var logDir: URL {
        appSupportRoot.appendingPathComponent("Logs", isDirectory: true)
    }

    static var engineLogFile: URL {
        logDir.appendingPathComponent("engine.log")
    }

    static var crashLogFile: URL {
        logDir.appendingPathComponent("crash.log")
    }

    static var modifierConfigFile: URL {
        appSupportRoot.appendingPathComponent("modifier_config.json")
    }

    static var testDefaultsFile: URL {
        appSupportRoot.appendingPathComponent("test_defaults.plist")
    }

    static var screenshotDir: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(appDisplayName)截图", isDirectory: true)
    }

    // MARK: - Isolated Preferences (0 cfprefsd pollution under RANCE10_HOME / headless)

    private static func readTestDefaultsDict() -> [String: Any] {
        guard let data = try? Data(contentsOf: testDefaultsFile),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return [:]
        }
        return plist
    }

    static func prefObject(forKey key: String) -> Any? {
        if isIsolatedTestMode {
            return readTestDefaultsDict()[key]
        }
        return UserDefaults.standard.object(forKey: key)
    }

    static func prefString(forKey key: String) -> String? {
        if isIsolatedTestMode {
            return readTestDefaultsDict()[key] as? String
        }
        return UserDefaults.standard.string(forKey: key)
    }

    static func prefInt(forKey key: String) -> Int {
        if isIsolatedTestMode {
            return (readTestDefaultsDict()[key] as? NSNumber)?.intValue ?? 0
        }
        return UserDefaults.standard.integer(forKey: key)
    }

    static func setPref(_ value: Any, forKey key: String) {
        if isIsolatedTestMode {
            ensureDirectories()
            var dict = readTestDefaultsDict()
            dict[key] = value
            if let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0) {
                try? data.write(to: testDefaultsFile, options: .atomic)
            }
            return
        }
        UserDefaults.standard.set(value, forKey: key)
    }

    static func ensureDirectories() {
        let fm = FileManager.default
        for dir in [appSupportRoot, saveDir, backupDir, logDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    static func isValidGameRoot(_ url: URL) -> Bool {
        let fm = FileManager.default
        let ain = url.appendingPathComponent("Rance10.ain").path
        let ini = url.appendingPathComponent("AliceStart.ini").path
        return fm.isReadableFile(atPath: ain) || fm.isReadableFile(atPath: ini)
    }

    static func resolveGameDirectory() -> URL? {
        if let saved = prefString(forKey: gameDirDefaultsKey) {
            let url = URL(fileURLWithPath: saved, isDirectory: true)
            if isValidGameRoot(url) {
                return url
            }
        }
        let defURL = URL(fileURLWithPath: defaultGameRoot, isDirectory: true)
        if isValidGameRoot(defURL) {
            setPref(defURL.path, forKey: gameDirDefaultsKey)
            return defURL
        }
        return promptForGameDirectory()
    }

    @discardableResult
    static func promptForGameDirectory() -> URL? {
        if alicehub_macos_is_headless() {
            fputs("HEADLESS: Rance10 game directory not found; refusing to open modal NSOpenPanel.\n", stderr)
            return nil
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "请选择《兰斯 10》游戏根目录（需包含 Rance10.ain）"
        panel.prompt = "选择游戏目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let chosen = panel.url else {
            return nil
        }
        if isValidGameRoot(chosen) {
            setPref(chosen.path, forKey: gameDirDefaultsKey)
            return chosen
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "未找到《兰斯 10》游戏文件"
        alert.informativeText = "所选目录中未检测到 Rance10.ain 或 AliceStart.ini：\(chosen.path)"
        alert.addButton(withTitle: "确定")
        alert.runModal()
        return nil
    }
}

enum Rance10Bridge {
    static let streamerModeBit: Int32 = 1 << 11
    static let treasure100Bit: Int32 = 1 << 10

    static let locks: [Rance10LockItem] = [
        .init(bit: 1 << 0, title: "锁定我方满生命"),
        .init(bit: 1 << 1, title: "锁定无限 AP"),
        .init(bit: 1 << 2, title: "锁定 999 连击加成"),
        .init(bit: 1 << 3, title: "锁定战斗回合为 1"),
        .init(bit: 1 << 4, title: "敌方 1 血秒杀"),
        .init(bit: 1 << 5, title: "敌方 0 攻击 0 防御"),
        .init(bit: 1 << 6, title: "全员蓄力必暴连击"),
        .init(bit: 1 << 7, title: "技能无限使用次数"),
        .init(bit: 1 << 8, title: "无限悔棋打火机"),
        .init(bit: 1 << 9, title: "资源保底不低于 999"),
        .init(bit: 1 << 10, title: "宝箱 100% 掉落"),
    ]

    static let cheatPresets: [(code: String, desc: String)] = [
        ("界徐盛", "解禁全部作弊码限制"),
        ("whosyourdaddy", "击杀当前敌人"),
        ("血量全满", "战斗中我方血量全满"),
        ("重开", "重新开始当前战斗"),
        ("打败哈尼王", "开启兰斯世界模式"),
        ("111", "遗物图鉴全展示"),
        ("panzer", "获得游戏管理者卡牌"),
        ("餐券10", "增加 10 张餐券"),
        ("部队点数up10", "增加 10 点部队点数"),
        ("exp道具", "获得 1 个 EXP 道具"),
        ("难度up4", "难度 +4"),
        ("4000flag200", "等级上限额外 +200"),
        ("1505flag1", "开启装备解封模式"),
        ("1522flag1", "重置任务技能状态"),
        ("2222flag0", "清空敌方盾与复生"),
        ("2233flag0", "清空敌方自动恢复次数"),
        ("Lv42 兰斯卡牌追加", "追加指定卡牌模板"),
        ("技能识别", "识别正中间角色技能编号"),
        ("装备识别", "识别当前武器与防具代码"),
        ("梗概关闭", "关闭梗概模式"),
        ("灌注Eins陈谢谢喵", "关闭主播模式"),
    ]

    static let resourceFields: [Rance10FieldSpec] = [
        .init(key: "turn", label: "当前回合"),
        .init(key: "difficulty", label: "游戏难度"),
        .init(key: "foodTicket", label: "食券数量"),
        .init(key: "honor", label: "勋章数量"),
        .init(key: "friendPoint", label: "友情点数"),
        .init(key: "totalExp", label: "累计经验"),
        .init(key: "partyRank", label: "部队等级"),
        .init(key: "itemStar", label: "装备星级"),
        .init(key: "hannyZippo", label: "悔棋打火机次数"),
    ]

    static let partyFields: [Rance10FieldSpec] = [
        .init(key: "partyHp", label: "当前部队 HP"),
        .init(key: "partyMaxHp", label: "最大部队 HP"),
        .init(key: "partyAvailCount", label: "出击人数上限"),
        .init(key: "partyIsFixStatus", label: "固定属性开关 (0/1)"),
        .init(key: "partyAtk", label: "部队基础攻击力"),
        .init(key: "atkPerPhys", label: "物理攻击加成 %"),
        .init(key: "atkPerMag", label: "魔法攻击加成 %"),
        .init(key: "defPerPhys", label: "物理防御加成 %"),
        .init(key: "defPerMag", label: "魔法防御加成 %"),
        .init(key: "perCrit", label: "暴击率加成 %"),
        .init(key: "perMulti", label: "连击率加成 %"),
        .init(key: "perExpUp", label: "经验获取加成 %"),
        .init(key: "perFindTreasure", label: "宝箱发现率 %"),
    ]

    static let worldFields: [Rance10FieldSpec] = [
        .init(key: "humanCount", label: "人类存活人口"),
        .init(key: "humanDead", label: "人类死亡人口"),
        .init(key: "seaPlayerArmy", label: "海上船团兵力"),
        .init(key: "leazasPArmy", label: "利萨斯 我军兵力"),
        .init(key: "helmanPArmy", label: "赫尔曼 我军兵力"),
        .init(key: "zethPArmy", label: "赛斯 我军兵力"),
        .init(key: "freeCitiesPArmy", label: "自由都市 我军兵力"),
        .init(key: "leazasEArmy", label: "利萨斯 魔军兵力"),
        .init(key: "helmanEArmy", label: "赫尔曼 魔军兵力"),
        .init(key: "zethEArmy", label: "赛斯 魔军兵力"),
        .init(key: "freeCitiesEArmy", label: "自由都市 魔军兵力"),
    ]

    static let cardFields: [Rance10FieldSpec] = [
        .init(key: "setCardCount", label: "全已持卡牌叠卡数设为"),
        .init(key: "cardAtkBonus", label: "全卡牌攻击加成"),
        .init(key: "cardHpBonus", label: "全卡牌生命加成"),
        .init(key: "setCharStar", label: "全角色星级设为"),
        .init(key: "setCharExp", label: "全角色经验设为"),
    ]

    static let battleFields: [Rance10FieldSpec] = [
        .init(key: "battleAp", label: "当前战斗 AP"),
        .init(key: "battleCombo", label: "当前连击数"),
        .init(key: "battleRound", label: "当前战斗回合"),
    ]

    static let saveFieldLabels: [String: String] = [
        "turn": "当前回合",
        "chapter": "章节编号",
        "difficulty": "游戏难度",
        "battleCount": "累计战斗场次",
        "curseTurn": "诅咒回合",
        "foodTicket": "食券数量",
        "honor": "勋章数量",
        "friendPoint": "友情点数",
        "totalExp": "累计总经验",
        "partyRank": "部队等级",
        "partyBonusMaxPoint": "部队强化点数上限",
        "itemStar": "装备星级",
        "hannyZippo": "悔棋打火机剩余次数",
        "isUsedHannyZippo": "是否使用过打火机 (0/1)",
        "partyHp": "部队当前 HP",
        "partyMaxHp": "部队最大 HP",
        "partyAtk": "部队基础攻击力",
        "partyAvailCount": "可出击人数",
        "partyIsFixStatus": "固定属性模式 (0/1)",
        "allStatusPer": "批量统一全属性加成 %",
        "statusMaxPer": "全属性上限加成 %",
        "perHpUp": "HP 上限加成 %",
        "atkPerPhys": "物理攻击加成 %",
        "atkPerMag": "魔法攻击加成 %",
        "defPerPhys": "物理防御加成 %",
        "defPerMag": "魔法防御加成 %",
        "addPerHit": "命中率加成 %",
        "perAvoid": "回避率加成 %",
        "perCrit": "暴击率加成 %",
        "perMulti": "连击率加成 %",
        "perExpUp": "经验加成 %",
        "perAutoHeal": "自动回复比例 %",
        "perAutoAtk": "自动攻击加成 %",
        "perInjection": "突击加成 %",
        "decBadCond": "异常状态抗性 %",
        "perFindTreasure": "宝箱掉落率 %",
        "treasureNotGetCount": "未出宝箱保底计数",
        "rareLuck": "稀有掉落幸运值",
        "setCardCount": "批量设置全卡牌叠卡数",
        "addCardCount": "批量增加全卡牌叠卡数",
        "cardAtkBonus": "全卡牌攻击加成",
        "cardHpBonus": "全卡牌生命加成",
        "setCharStar": "批量设置全角色星级",
        "setCharExp": "批量设置全角色经验",
        "humanCount": "人类存活人口",
        "humanDead": "人类死亡人口",
        "humanAlivePer": "人类存活率 %",
        "humanDeadPer": "人类死亡率 %",
        "seaPlayerArmy": "海上船团我军兵力",
        "seaEnemyArmy": "海上魔军兵力",
        "leazasPArmy": "利萨斯我军兵力",
        "leazasEArmy": "利萨斯魔军兵力",
        "leazasState": "利萨斯国家状态",
        "helmanPArmy": "赫尔曼我军兵力",
        "helmanEArmy": "赫尔曼魔军兵力",
        "helmanState": "赫尔曼国家状态",
        "zethPArmy": "赛斯我军兵力",
        "zethEArmy": "赛斯魔军兵力",
        "zethState": "赛斯国家状态",
        "freeCitiesPArmy": "自由都市我军兵力",
        "freeCitiesEArmy": "自由都市魔军兵力",
        "freeCitiesState": "自由都市国家状态",
        "countryPlayerArmy": "四国我军兵力数组 [利,赫,赛,自]",
        "countryEnemyArmy": "四国魔军兵力数组 [利,赫,赛,自]",
        "countryState": "四国状态数组 [利,赫,赛,自]",
        "subArmy": "支援军团数组 [残兵,矮人,将领,哈尼]",
        "subGeneral": "将领支援值",
        "subHanny": "哈尼支援值",
        "subDwarf": "矮人支援值",
        "subRemnant": "残兵支援值",
    ]

    static let arraySaveKeys: [String] = [
        "countryState",
        "countryPlayerArmy",
        "countryEnemyArmy",
        "subArmy",
    ]

    static let writableSaveKeys: Set<String> = Set(saveFieldLabels.keys).subtracting(arraySaveKeys)

    static let globalSaveFields: [Rance10GlobalFieldSpec] = [
        .init(key: "totalClearPoint", label: "周回 CP (totalClearPoint)", maxDefault: 999),
        .init(key: "clearBPointMax", label: "第二部最高 CP (clearBPointMax)", maxDefault: 999),
        .init(key: "AutoBattleMedal", label: "自动战斗勋章", maxDefault: 999),
        .init(key: "AchievementPoint", label: "实绩点数", maxDefault: 999),
        .init(key: "TotalClearCount", label: "总通关次数", maxDefault: 99),
        .init(key: "Clear_A_Count", label: "A 路线通关次数", maxDefault: 99),
        .init(key: "Clear_B_Count", label: "B 路线通关次数", maxDefault: 99),
        .init(key: "Clear_C_Count", label: "C 路线通关次数", maxDefault: 99),
        .init(key: "BestScore", label: "最高得分", maxDefault: 999_999),
        .init(key: "LeaderSmallestTurn", label: "魔王最少回合", maxDefault: 1),
        .init(key: "RealSmallestTurn", label: "第二部最少回合", maxDefault: 1),
        .init(key: "CollectionClearB", label: "第二部通关标志 (0/1)", maxDefault: 1, isFlag: true),
        .init(key: "OpenMonsterpedia", label: "魔物图鉴开启标志 (0/1)", maxDefault: 1, isFlag: true),
        .init(key: "TrophyComplete", label: "实绩全达成标志 (0/1)", maxDefault: 1, isFlag: true),
        .init(key: "CardComplete", label: "卡牌全收集标志 (0/1)", maxDefault: 1, isFlag: true),
        .init(key: "gamePlayCount", label: "周回游玩次数", maxDefault: 50, requiredSource: "hasGlobal"),
        .init(key: "itemStarRank", label: "装备星级上限", maxDefault: 20, requiredSource: "hasGlobal"),
        .init(key: "leaderAtkRatio", label: "首领攻击倍率（支持小数）", maxDefault: 10, requiredSource: "hasCollection", isDecimal: true),
        .init(key: "trophyExpBonus", label: "实绩经验加成 %", maxDefault: 9999, requiredSource: "hasCollection"),
        .init(key: "trophyStatusMaxPer", label: "实绩属性上限加成 %", maxDefault: 999, requiredSource: "hasCollection"),
        .init(key: "setAllCharRank", label: "批量设置全角色阶级", maxDefault: 10, requiredSource: "hasGlobal", isBatch: true),
        .init(key: "setTakeOverCardCount", label: "批量设置继承卡张数", maxDefault: 99, requiredSource: "hasGlobal", isBatch: true),
    ]

    private static let fontScaleDefaultsKey = "Rance10FontScalePct"
    private static let scrollScaleDefaultsKey = "Rance10ScrollbarScalePct"
    private static let supersamplingDefaultsKey = "Rance10Supersampling"

    /// Renders runtime text and UI surfaces at 2x Retina density (3840x2160 internal FBO).
    /// Enabled by default now that dilated outline glyphs are cached in GL_R8.
    /// Read once at launch; changes apply on next restart.
    static var supersampling: Bool {
        get { (Rance10Paths.prefObject(forKey: supersamplingDefaultsKey) as? NSNumber)?.boolValue ?? true }
        set { Rance10Paths.setPref(newValue, forKey: supersamplingDefaultsKey) }
    }

    static func initializeModifierRuntime() {
        Rance10Paths.ensureDirectories()
        modifier_api_set_config_path(Rance10Paths.modifierConfigFile.path)
        modifier_api_set_ui_scale_game_key("Rance10")
        let savedFont = Rance10Paths.prefInt(forKey: fontScaleDefaultsKey)
        let savedScroll = Rance10Paths.prefInt(forKey: scrollScaleDefaultsKey)
        if savedFont > 0 || savedScroll > 0 {
            let f = savedFont > 0 ? savedFont : 100
            let s = savedScroll > 0 ? savedScroll : 100
            modifier_api_set_ui_scale(Int32(f), Int32(s))
        }
    }

    static var lockMask: Int32 {
        get { modifier_api_get_lock_mask(MODIFIER_LOCK_RANCE10) }
        set { modifier_api_set_lock_mask(MODIFIER_LOCK_RANCE10, newValue) }
    }

    static func toggleLockBit(_ bit: Int32) {
        let cur = lockMask
        if (cur & bit) != 0 {
            lockMask = cur & ~bit
        } else {
            lockMask = cur | bit
        }
    }

    static func isLockEnabled(_ bit: Int32) -> Bool {
        (lockMask & bit) != 0
    }

    static var fontScalePct: Int {
        let v = Int(modifier_api_get_font_scale())
        return v > 0 ? v : 100
    }

    static var scrollbarScalePct: Int {
        let v = Int(modifier_api_get_scrollbar_scale())
        return v > 0 ? v : 100
    }

    static func setUIScale(fontPct: Int, scrollbarPct: Int) {
        let f = min(max(fontPct, 75), 160)
        let s = min(max(scrollbarPct, 100), 300)
        Rance10Paths.setPref(f, forKey: fontScaleDefaultsKey)
        Rance10Paths.setPref(s, forKey: scrollScaleDefaultsKey)
        modifier_api_set_ui_scale(Int32(f), Int32(s))
    }

    static func liveStateJSON() -> String? {
        guard let raw = modifier_api_get_live_state_json() else { return nil }
        defer { free(raw) }
        return String(cString: raw)
    }

    static func liveState() -> [String: Any] {
        guard let json = liveStateJSON(),
              let data = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return dict
    }

    static func intValue(_ any: Any?) -> Int? {
        guard let num = any as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() else {
            return nil
        }
        return num.intValue
    }

    static func intArrayValue(_ any: Any?) -> [Int]? {
        guard let arr = any as? [Any], !arr.isEmpty else { return nil }
        var out: [Int] = []
        out.reserveCapacity(arr.count)
        for elem in arr {
            guard let v = intValue(elem) else { return nil }
            out.append(v)
        }
        return out
    }

    static func sendLiveAction(_ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else {
            return
        }
        modifier_api_apply_live_action(json)
    }

    static func isStreamerModeSupported(in state: [String: Any]) -> Bool {
        guard let num = state["streamerModeSupported"] as? NSNumber,
              CFGetTypeID(num) == CFBooleanGetTypeID() else {
            return false
        }
        return num.boolValue
    }

    static func streamerModeEnabled(in state: [String: Any]) -> Bool {
        if let m = intValue(state["streamerMode"]) {
            return m != 0
        }
        let gameCfgPath = Rance10Paths.saveDir.appendingPathComponent("GameConfig.asd").path
        let diskMode = modifier_api_read_streamer_mode(gameCfgPath)
        if diskMode >= 0 {
            return diskMode != 0
        }
        return (lockMask & streamerModeBit) == 0
    }

    static func setStreamerMode(_ enabled: Bool) {
        let cur = lockMask
        lockMask = enabled ? (cur & ~streamerModeBit) : (cur | streamerModeBit)
        let gameCfgPath = Rance10Paths.saveDir.appendingPathComponent("GameConfig.asd").path
        if FileManager.default.fileExists(atPath: gameCfgPath) {
            _ = modifier_api_write_streamer_mode(gameCfgPath, enabled)
        }
        sendLiveAction(enabled ? ["streamerMode": 1] : ["streamerMode": 0, "streamerPopup": true])
    }

    static func sendCheatCode(_ raw: String) -> Bool {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
        guard !code.isEmpty else { return false }
        let disableCodes: Set<String> = ["关闭主播模式", "灌注Eins陈谢谢喵", "关注Eins陈谢谢喵"]
        if disableCodes.contains(code) {
            setStreamerMode(false)
            return true
        }
        if code == "开启主播模式" {
            setStreamerMode(true)
            return true
        }
        sendLiveAction(["cheatCode": code])
        return true
    }

    // MARK: - Save & Backup Helpers

    static func listProgressSaves() -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: Rance10Paths.saveDir, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return []
        }
        return items.filter { url in
            url.lastPathComponent.range(of: #"^(LocalSave\d+|\d{2,4})\.asd$"#, options: [.regularExpression, .caseInsensitive]) != nil
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func readLocalSaveSummary(_ url: URL) -> [String: Any] {
        guard let raw = modifier_api_read_local_save_summary(url.path) else { return [:] }
        defer { free(raw) }
        guard let data = String(cString: raw).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    @discardableResult
    static func requireBackupIfSaveDataNonEmpty(reason: String) throws -> URL? {
        Rance10Paths.ensureDirectories()
        savedata_flush_on_background()
        let fm = FileManager.default
        let items = ((try? fm.contentsOfDirectory(atPath: Rance10Paths.saveDir.path)) ?? [])
            .filter { $0 != ".DS_Store" }
        if items.isEmpty {
            return nil
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd_HHmmss_SSS"
        var dstURL = Rance10Paths.backupDir.appendingPathComponent("SaveBackup_\(df.string(from: Date()))_\(reason).zip")
        var suffix = 1
        while fm.fileExists(atPath: dstURL.path) {
            dstURL = Rance10Paths.backupDir.appendingPathComponent("SaveBackup_\(df.string(from: Date()))_\(suffix)_\(reason).zip")
            suffix += 1
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-c", "-k", "--keepParent", Rance10Paths.saveDir.path, dstURL.path]
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            try? fm.removeItem(at: dstURL)
            throw NSError(
                domain: "Rance10SaveEditor",
                code: 10,
                userInfo: [NSLocalizedDescriptionKey: "自动备份现有存档失败（无法启动 ditto：\(error.localizedDescription)），已中止覆盖以保护原存档。"]
            )
        }
        let size = (try? fm.attributesOfItem(atPath: dstURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard proc.terminationStatus == 0, fm.fileExists(atPath: dstURL.path), size > 0 else {
            try? fm.removeItem(at: dstURL)
            throw NSError(
                domain: "Rance10SaveEditor",
                code: 11,
                userInfo: [NSLocalizedDescriptionKey: "自动备份现有存档失败（ditto 退出码 \(proc.terminationStatus)），已中止后续写入以保护原存档。"]
            )
        }
        return dstURL
    }

    @discardableResult
    static func createSaveBackup(reason: String = "manual") -> URL? {
        try? requireBackupIfSaveDataNonEmpty(reason: reason)
    }

    static func writeLocalSave(_ url: URL, changes: [String: Any]) throws {
        let fm = FileManager.default
        _ = try requireBackupIfSaveDataNonEmpty(reason: "local_edit")
        let bak = url.appendingPathExtension("mod.bak")
        if fm.fileExists(atPath: bak.path) {
            try fm.removeItem(at: bak)
        }
        try fm.copyItem(at: url, to: bak)
        let data = try JSONSerialization.data(withJSONObject: changes)
        guard let json = String(data: data, encoding: .utf8),
              modifier_api_write_local_save_mod(url.path, json) else {
            throw NSError(domain: "Rance10SaveEditor", code: 1, userInfo: [NSLocalizedDescriptionKey: "引擎写入存档修改失败"])
        }
    }

    static func readGlobalSaveSummary() -> [String: Any] {
        let fm = FileManager.default
        let globalPath = Rance10Paths.saveDir.appendingPathComponent("GlobalSave.asd").path
        let collPath = Rance10Paths.saveDir.appendingPathComponent("Collection.asd").path
        let commonPath = Rance10Paths.saveDir.appendingPathComponent("CommonSystemData.sav").path
        let hasG = fm.fileExists(atPath: globalPath)
        let hasC = fm.fileExists(atPath: collPath)
        let hasCSD = fm.fileExists(atPath: commonPath)
        guard hasG || hasC || hasCSD else {
            return [:]
        }
        // csd_resolve_path uses globalPath or collPath directory as anchor to find CommonSystemData.sav
        let gArg = hasG ? globalPath : (hasCSD ? globalPath : "")
        let cArg = hasC ? collPath : ""
        guard let raw = modifier_api_read_global_save_summary(gArg, cArg) else {
            return [:]
        }
        defer { free(raw) }
        guard let data = String(cString: raw).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    static func writeGlobalSave(changes: [String: Any]) throws {
        let fm = FileManager.default
        let globalPath = Rance10Paths.saveDir.appendingPathComponent("GlobalSave.asd").path
        let collPath = Rance10Paths.saveDir.appendingPathComponent("Collection.asd").path
        let commonPath = Rance10Paths.saveDir.appendingPathComponent("CommonSystemData.sav").path
        let hasG = fm.fileExists(atPath: globalPath)
        let hasC = fm.fileExists(atPath: collPath)
        let hasCSD = fm.fileExists(atPath: commonPath)
        guard hasG || hasC || hasCSD else {
            throw NSError(
                domain: "Rance10SaveEditor",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "存档目录中尚未生成 GlobalSave.asd / Collection.asd / CommonSystemData.sav"]
            )
        }
        _ = try requireBackupIfSaveDataNonEmpty(reason: "global_edit")
        let gArg = hasG ? globalPath : (hasCSD ? globalPath : "")
        let cArg = hasC ? collPath : ""
        let data = try JSONSerialization.data(withJSONObject: changes)
        guard let json = String(data: data, encoding: .utf8),
              modifier_api_write_global_save_mod(gArg, cArg, json) else {
            throw NSError(domain: "Rance10SaveEditor", code: 2, userInfo: [NSLocalizedDescriptionKey: "写入全局周回存档失败"])
        }
        savedata_set_skip_global_flush_on_exit(true)
    }

    static func importExternalSaves(from folder: URL) throws -> Int {
        Rance10Paths.ensureDirectories()
        let fm = FileManager.default
        let allowedExts: Set<String> = ["asd", "vsf", "sav", "rsm", "qnt"]

        var scanFolder = folder
        let topEntries = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        let hasTopLevelSave = topEntries.contains { url in
            allowedExts.contains(url.pathExtension.lowercased()) &&
                ((try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true)
        }
        if !hasTopLevelSave {
            let subSave = folder.appendingPathComponent("SaveData", isDirectory: true)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: subSave.path, isDirectory: &isDir), isDir.boolValue {
                scanFolder = subSave
            }
        }

        let entries = try fm.contentsOfDirectory(at: scanFolder, includingPropertiesForKeys: [.isRegularFileKey])
        let candidates = entries.filter { url in
            allowedExts.contains(url.pathExtension.lowercased()) &&
                ((try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true)
        }
        if candidates.isEmpty {
            throw NSError(
                domain: "Rance10SaveEditor",
                code: 7,
                userInfo: [NSLocalizedDescriptionKey: "所选目录（及其 SaveData 子目录）中未找到可导入的存档文件（.asd / .sav / .vsf / .rsm / .qnt）。"]
            )
        }

        _ = try requireBackupIfSaveDataNonEmpty(reason: "before_import")
        var unreadable: [String] = []
        var copied = 0
        for src in candidates {
            guard fm.isReadableFile(atPath: src.path) else {
                unreadable.append(src.lastPathComponent)
                continue
            }
            let dst = Rance10Paths.saveDir.appendingPathComponent(src.lastPathComponent)
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst)
            }
            if !modifier_api_export_pc_save_file(src.path, dst.path) {
                try fm.copyItem(at: src, to: dst)
            }
            copied += 1
        }
        if copied > 0 {
            savedata_set_skip_global_flush_on_exit(true)
        }
        if !unreadable.isEmpty {
            let preview = unreadable.prefix(8).joined(separator: "、") + (unreadable.count > 8 ? " 等" : "")
            throw NSError(
                domain: "Rance10SaveEditor",
                code: 5,
                userInfo: [NSLocalizedDescriptionKey: "已导入 \(copied) 个可读文件，另有 \(unreadable.count) 个文件无读取权限（\(preview)）。\n可在终端执行：\nsudo chown -R \"$(id -un):staff\" \"\(scanFolder.path)\" && chmod -R u+r \"\(scanFolder.path)\""]
            )
        }
        return copied
    }

    static let globalUnlockFileNames: [String] = [
        "GlobalSave.asd",
        "Collection.asd",
        "CommonSystemData.sav",
        "AFCGMode.asd",
        "AFBGMMode.asd",
        "AFCommon.asd",
        "AFInfo.asd",
        "After.asd",
        "GameEnquete.asd",
    ]

    static let excludedConfigFileNames: Set<String> = [
        "gameconfig.asd",
        "afconfig.asd",
        "3dconfig.vsf",
        "windowsetting.sav",
        "windowsetting.json",
        "volume.sav",
        "mousecursorsetting.sav",
        "showdpsetting.sav",
        "msgskip.msk",
    ]

    static func applyFullUnlockSaves(includeProgressSlots: Bool = false, gameDirectory: URL? = nil) throws {
        guard let zipPath = Bundle.main.path(forResource: "full_unlock_saves", ofType: "zip") else {
            throw NSError(domain: "Rance10SaveEditor", code: 3, userInfo: [NSLocalizedDescriptionKey: "未在应用资源包中找到 full_unlock_saves.zip"])
        }
        Rance10Paths.ensureDirectories()
        _ = try requireBackupIfSaveDataNonEmpty(reason: includeProgressSlots ? "before_full_unlock_with_slots" : "before_full_unlock")

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("rance10_unlock_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-o", "-q", zipPath, "-d", tempDir.path]
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw NSError(domain: "Rance10SaveEditor", code: 4, userInfo: [NSLocalizedDescriptionKey: "解压全回想解锁存档失败"])
        }

        let extracted = (try? fm.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        var extractedByLower: [String: URL] = [:]
        for u in extracted {
            extractedByLower[u.lastPathComponent.lowercased()] = u
        }

        var installed = 0
        for canonical in globalUnlockFileNames {
            guard let src = extractedByLower[canonical.lowercased()], fm.fileExists(atPath: src.path) else { continue }
            let dst = Rance10Paths.saveDir.appendingPathComponent(canonical)
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst)
            }
            if !modifier_api_export_pc_save_file(src.path, dst.path) {
                try fm.copyItem(at: src, to: dst)
            }
            installed += 1
        }

        if includeProgressSlots {
            let root = gameDirectory ?? URL(fileURLWithPath: Rance10Paths.defaultGameRoot, isDirectory: true)
            let patchSaveDir = root.appendingPathComponent("补丁/rance10全回想存档/SaveData", isDirectory: true)
            if let patchEntries = try? fm.contentsOfDirectory(at: patchSaveDir, includingPropertiesForKeys: [.isRegularFileKey]) {
                let allowedSlotExts: Set<String> = ["asd", "vsf", "sav", "rsm", "qnt"]
                let globalLowerSet = Set(globalUnlockFileNames.map { $0.lowercased() })
                var unreadableSlots: [String] = []
                for src in patchEntries {
                    let lowerName = src.lastPathComponent.lowercased()
                    let ext = src.pathExtension.lowercased()
                    guard allowedSlotExts.contains(ext),
                          !excludedConfigFileNames.contains(lowerName),
                          !globalLowerSet.contains(lowerName),
                          ((try? src.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true) else {
                        continue
                    }
                    guard fm.isReadableFile(atPath: src.path) else {
                        unreadableSlots.append(src.lastPathComponent)
                        continue
                    }
                    let dst = Rance10Paths.saveDir.appendingPathComponent(src.lastPathComponent)
                    if fm.fileExists(atPath: dst.path) {
                        try fm.removeItem(at: dst)
                    }
                    if !modifier_api_export_pc_save_file(src.path, dst.path) {
                        try fm.copyItem(at: src, to: dst)
                    }
                    installed += 1
                }
                if !unreadableSlots.isEmpty {
                    let preview = unreadableSlots.prefix(6).joined(separator: "、")
                    throw NSError(
                        domain: "Rance10SaveEditor",
                        code: 8,
                        userInfo: [NSLocalizedDescriptionKey: "全局解锁已导入，但补丁目录中有 \(unreadableSlots.count) 个预设存档槽无读取权限（\(preview)）。\n请执行：sudo chown -R \"$(id -un):staff\" \"\(patchSaveDir.path)\" && chmod -R u+r \"\(patchSaveDir.path)\""]
                    )
                }
            }
        }

        if installed == 0 {
            throw NSError(domain: "Rance10SaveEditor", code: 6, userInfo: [NSLocalizedDescriptionKey: "解锁包中未找到全局回想/图鉴存档文件"])
        }
        savedata_set_skip_global_flush_on_exit(true)
    }
}
