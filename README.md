# 兰斯10 · Mac 原生移植

**简体中文** | [日本語](README.ja.md) | [English](README.en.md)

把 AliceSoft《兰斯10》（System 4 引擎）做成在 Apple Silicon 上原生运行的 macOS 应用：arm64 指令，OpenGL ES 经 ANGLE 转到 Metal，不经过 Wine、CrossOver 或 Rosetta。

引擎是 [AliceHub](https://github.com/TomorrowX6/AliceHub) 中的 [xsystem4](https://github.com/nunuhara/xsystem4)。本仓库在它上面加了 macOS 平台层和 Swift/AppKit 外壳，带中文菜单、局内修改器和存档修改器。

本仓库**不含任何游戏文件**，请自行购买正版游戏。构建和运行时只读取您自己的游戏目录，不会修改它，也不会把游戏复制进应用。

> 这是非官方移植，与 AliceSoft 无关。

## 原理

- xsystem4 和它的依赖（SDL2、FreeType、libjpeg-turbo、libwebp、libpng、libsndfile、libvorbis、libopus、libffi、libdeflate、cglm）全部从官方发布包下载，静态编译成 arm64，链接进同一个可执行文件。
- OpenGL ES 由 ANGLE 的 Metal 后端提供。构建脚本从本机已安装的 Chrome、Edge 或任一 Electron 应用里取出 arm64 版的 `libEGL.dylib` 和 `libGLESv2.dylib`（BSD 许可证），放进应用。
- 应用原位读取游戏目录。存档、设置和日志放在 `~/Library/Application Support/Rance10/`。

## 测试环境

| 项目 | 版本 |
|---|---|
| 机型 | Apple M1 Pro（MacBook Pro 16 英寸） |
| 系统 | macOS 27.2.1（26B131） |
| Xcode | 27.2（27B52），Apple clang 21.0.0，Swift 6.4.2 |
| Homebrew | cmake 4.5.1、ninja 1.13.2、bison 3.8.2、flex 2.7.3、pkgconf 3.0.11 |

**系统要求**：Apple Silicon Mac，Xcode 26 或更新版本。我们只在上表环境中构建和测试过；更早的 macOS 或 Xcode 版本不保证能编译或运行。生成的应用标注的最低系统是 macOS 14，但在 27.2 以下没有测试过。

## 已测试的游戏版本

《兰斯10》简体中文版，`Version.txt` 为 1.04。其他版本（日文原版、英文版等）没有测试过。

| 文件 | SHA-256 |
|---|---|
| `Rance10.ain` | `18dd09207ec62e1543033c4bd7801386132ab1879c82c4425d493f4bb14b9d8f` |

哈希对不上不代表一定不能用，只说明那个版本没有测试过。

## 依赖

- Xcode（含命令行工具，自带 `python3`）
- Homebrew：`brew install cmake ninja bison flex pkgconf`。macOS 自带的 bison 太旧，构建脚本会改用 Homebrew 的版本。
- 一个内置 ANGLE 的应用，装在 `/Applications`：Google Chrome、Microsoft Edge，或任一 Electron 应用（如 Visual Studio Code）。也可以设置 `ANGLE_LIB_DIR` 指向含 `libEGL.dylib` 和 `libGLESv2.dylib` 的目录。提取过一次后会一直使用 `macos/build/angle` 里的这份，设置 `ANGLE_RESTAGE=1` 可以重新提取。
- 网络：首次构建会下载 SDL2 2.30.9、FreeType 2.15.0、libjpeg-turbo 3.1.0、libwebp 1.3.2、libpng 1.6.47、libogg 1.3.5、libvorbis 1.3.7、opus 1.5.2、libsndfile（kichikuou 分支）、libffi 3.4.6、libdeflate 1.25、cglm 0.9.2 的源码和 Khronos 头文件。发布包都有哈希校验；FreeType 按 git 标签获取，Khronos 头文件取自其主分支。

## 构建

```sh
GAME_DIR="/path/to/兰斯10" macos/build-app.sh
```

- 生成 `~/Applications/兰斯10.app`。想放到别处，设置 `APP_OUT_DIR`。构建先在临时目录完成严格验签再原子安装；若目标位置已有同名应用，会先移入 `~/.Trash` 留作回滚副本。
- 首次构建会下载并编译全部依赖，需要几分钟。之后脚本会自动检测引擎 C/ObjC 源码新鲜度决定是否重编；加 `--rebuild-native` 可强制重新编译引擎。
- `GAME_DIR` 用来提取 `Rance10.exe` 的图标，以及打包全回想存档（见下）。不设置也能构建，只是图标会换成 AliceHub 的图标，首次启动时再选择游戏目录。
- 全回想存档：如果游戏目录里有 `补丁/rance10全回想存档/SaveData`（中文版补丁自带），构建时会按严格的 9 文件全局白名单（不打包进度槽与配置档）打入应用，之后可从菜单备份后导入。

## 运行

- 首次启动时，如果在默认位置（`~/Projects/Gal/Rance/Rance10_CN`）找不到游戏，会弹出对话框让您选择游戏根目录（含 `Rance10.ain` 的那一层），之后会记住这个位置。
- 存档、设置、日志：`~/Library/Application Support/Rance10/`。所有引擎与 HLL 写入均隔离在存档目录内，采用 `tmp → fflush → fsync → rename` + 父目录 `fsync` 原子落盘，绝不写入原游戏目录。
- 按窗口所在屏幕刷新率动态感知：在 120 Hz ProMotion 屏上锁稳 60 帧（且外部 PC `GameConfig.asd` 不会反关 VSync），60 Hz 屏走硬件垂直同步。OP 视频支持左键单击 / 回车 / 空格 / Esc 直接跳过；触控板双指滚动按步长累加防连跳。
- 菜单（简体中文）：
  - 「编辑」：标准撤销/剪切/拷贝/粘贴/全选（支持游戏内自绘输入框与面板 `⌘V` 粘贴，双字节中文退格无半截乱码）
  - 「显示与缩放」：唯一全屏幕入口（`⌃⌘F`，自动扣除刘海安全区）、窗口尺寸预设（含 `1920×1080` 与 `⌘0` 铺满桌面可用区居中）、界面字体与滚动条缩放、Retina 2× 文字超采样（默认开启，`3840×2160` 内部 FBO，保留菜单栏与修改器面板开关，切换后重启生效）、无损截图（`⇧⌘S`，不与存档编辑器 `⌘S` 冲突）
  - 「修改器」：局内实时修改面板（`⌘M`，最小化已改绑 `⌥⌘M` 避免冲突）、一键清除所有锁定
  - 「存档与帮助」：存档与周回修改器（`⇧⌘E` 一键开合，支持 CP/勋章/实绩等 22 项全局周回编辑、全能力倍率与四国数组）、强制校验 ZIP 备份存档、导入 PC 存档（自动识别 `SaveData` 子目录）、白名单导入全回想存档（热导入后防退出时旧内存回写覆盖）、键盘与触控板操作说明、电子说明书、引擎日志、重新指定游戏目录

## 与上游的差异

本仓库首个提交为 AliceHub `2816340` 中 macOS 构建用到的文件（不含上游 CI 配置）；后续已同步上游 AliceHub 至 `0353203`（含 #191–#207，包括 System 4.0–4.3 原生 Windows PC 存档兼容等更新），并在此之上叠加本移植的 macOS 改动：

- 新增 `macos/`：引擎的 macOS 平台层、构建脚本、《兰斯10》的 AppKit/SwiftUI 原生外壳、局内修改器与离线存档/周回修改器
- 修改 `xsystem4/`：macOS 构建与多屏 60 FPS 节拍、Retina 2× 超采样与字形缓存、原子写盘与只读游戏目录隔离、失焦/弹窗清键与后台刷盘、触控板滚轮累加、自绘输入框中文粘贴与截断、修改器接口等

想看全部改动：`git diff $(git rev-list --max-parents=0 HEAD) HEAD`

## 给 AI agent 的说明

如果您是替玩家构建的 agent：

1. 先向玩家要游戏目录的路径。不要把任何游戏文件复制或提交进仓库。
2. 用上面的 SHA-256 核对版本；对不上时先告诉玩家「这个版本没有测试过」，再继续。
3. 运行 `GAME_DIR=… macos/build-app.sh`。它会替换 `APP_OUT_DIR`（默认 `~/Applications`）里已有的 `兰斯10.app`，覆盖之前先问玩家。
4. 出错时先读脚本输出；引擎本体的编译日志在 `macos/build/native/` 下。

## 目录

| 路径 | 内容 |
|---|---|
| `macos/build-app.sh` | 构建并安装 `兰斯10.app` |
| `macos/build-native.sh`、`macos/CMakeLists.txt` | 下载并静态编译引擎与依赖（版本与哈希写在 CMakeLists.txt 里） |
| `macos/stage-angle.sh` | 从本机应用中提取 arm64 ANGLE，并下载 Khronos 头文件 |
| `macos/EnginePlatformMac.m`、`.h` | 引擎的 macOS 平台层：窗口与 Retina、60 帧节流、和外壳之间的桥接 |
| `macos/App/` | 《兰斯10》的 AppKit/SwiftUI 外壳：菜单、修改器面板、存档与卡片修改器 |
| `macos/install-full-saves.sh` | 用命令行把全回想存档装进存档目录（先自动备份） |
| `macos/extract_exe_icon.py` | 从 `Rance10.exe` 提取图标 |
| `xsystem4/` | 引擎（含本移植的修改） |
| `cmake/`、`ios/patch-libffi.cmake`、`project/…/ic_launcher.png` | 上游的构建辅助文件和备用图标 |

## 致谢

- [TomorrowX6/AliceHub](https://github.com/TomorrowX6/AliceHub)：本移植所基于的多平台 AliceSoft 引擎集合
- [nunuhara/xsystem4](https://github.com/nunuhara/xsystem4) 与 libsys4：System 4 引擎的开源实现
- [kichikuou/libsndfile](https://github.com/kichikuou/libsndfile)
- ANGLE（Google）、SDL2、FreeType、libjpeg-turbo、libwebp、libpng、Xiph.Org 的 ogg / vorbis / opus、libffi、libdeflate、cglm
- 备用字体：花园明朝 HanaMinA、VL Gothic（随 xsystem4 提供，许可证见 `xsystem4/fonts/`）

## 许可证

[GPL-2.0-or-later](LICENSE)，与上游一致。许可证不涵盖游戏本身。
