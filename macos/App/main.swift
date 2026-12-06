import AppKit
import Darwin
import Foundation

private let windowReadyCBridge: @convention(c) () -> Void = {
    MacMenuBarController.shared.installMenuBar()
}

private func redirectLogsIfNeeded() {
    if getenv("ALICEHUB_STDIO_DIRECT") != nil {
        return
    }
    // When launched from Finder or headless background runner (stderr is not a tty), redirect stdout & stderr to engine.log
    if isatty(STDERR_FILENO) == 0 || alicehub_macos_is_headless() {
        let logPath = Rance10Paths.engineLogFile.path
        let fd = open(logPath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        if fd >= 0 {
            dup2(fd, STDOUT_FILENO)
            dup2(fd, STDERR_FILENO)
            if fd > STDERR_FILENO {
                close(fd)
            }
            setvbuf(stdout, nil, _IOLBF, 0)
            setvbuf(stderr, nil, _IONBF, 0)
        }
    }
}

private func invokeXSystem4(arguments: [String]) -> Int32 {
    var cArgs: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
    cArgs.append(nil)
    defer {
        for ptr in cArgs where ptr != nil {
            free(ptr)
        }
    }
    return cArgs.withUnsafeMutableBufferPointer { buf in
        xsystem4_main(Int32(arguments.count), buf.baseAddress)
    }
}

private func normalizeCLIArguments(_ args: [String], relativeTo baseDir: URL) -> [String] {
    let pathTakingFlags: Set<String> = ["--audit", "-a", "--save-folder", "-s", "--config", "-c", "--ain", "--debug-info"]
    var out: [String] = []
    var expectPath = false
    for arg in args {
        if expectPath {
            expectPath = false
            if !arg.hasPrefix("/") {
                out.append(URL(fileURLWithPath: arg, relativeTo: baseDir).standardizedFileURL.path)
            } else {
                out.append(arg)
            }
            continue
        }
        if pathTakingFlags.contains(arg) {
            expectPath = true
            out.append(arg)
            continue
        }
        if let eqIdx = arg.firstIndex(of: "="), arg.hasPrefix("--") {
            let flag = String(arg[..<eqIdx])
            let val = String(arg[arg.index(after: eqIdx)...])
            if pathTakingFlags.contains(flag), !val.isEmpty, !val.hasPrefix("/") {
                let absVal = URL(fileURLWithPath: val, relativeTo: baseDir).standardizedFileURL.path
                out.append("\(flag)=\(absVal)")
                continue
            }
        }
        if !arg.hasPrefix("-"), !arg.hasPrefix("/") {
            let cand = URL(fileURLWithPath: arg, relativeTo: baseDir).standardizedFileURL
            if FileManager.default.fileExists(atPath: cand.path) {
                out.append(cand.path)
                continue
            }
        }
        out.append(arg)
    }
    return out
}

// MARK: - Entry Point

let launchWorkingDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)

Rance10Paths.ensureDirectories()
setenv("XSYSTEM4_HOME", Rance10Paths.appSupportRoot.path, 0)
setenv("XSYSTEM4_CRASH_LOG_PATH", Rance10Paths.crashLogFile.path, 0)
// Render runtime text/UI at Retina 2x density when enabled (existing env wins for A/B tests).
setenv("XSYS4_RENDER_SCALE", Rance10Bridge.supersampling ? "auto" : "1", 0)

let rawCLIArgs = Array(CommandLine.arguments.dropFirst())
let cliArgs = normalizeCLIArguments(rawCLIArgs, relativeTo: launchWorkingDir)

// Support headless CLI flags such as `--audit <path>` or `--version` directly
if cliArgs.contains("--audit") || cliArgs.contains("-a") || cliArgs.contains("--version") || cliArgs.contains("-v") || cliArgs.contains("--help") || cliArgs.contains("-h") {
    if let resPath = Bundle.main.resourcePath {
        FileManager.default.changeCurrentDirectoryPath(resPath)
    }
    alicehub_macos_setup_system_fonts()
    SDL_SetMainReady()
    let extraArgs = cliArgs.contains(where: { $0.hasPrefix("--save-folder") || $0 == "-s" })
        ? cliArgs
        : ["--save-folder", Rance10Paths.saveDir.path] + cliArgs
    let rc = invokeXSystem4(arguments: [Rance10Paths.appDisplayName] + extraArgs)
    exit(rc)
}

redirectLogsIfNeeded()

// IMPORTANT: Do NOT touch `NSApplication.shared` before `SDL_Init(SDL_INIT_VIDEO)`!
// SDL2's `Cocoa_RegisterApp()` checks `if (NSApp == nil)` to instantiate `SDLApplication`,
// set activation policy, create the macOS menu bar, and call `finishLaunching`.
guard let gameDir = Rance10Paths.resolveGameDirectory() else {
    exit(1)
}

if let resPath = Bundle.main.resourcePath {
    FileManager.default.changeCurrentDirectoryPath(resPath)
}

NotificationCenter.default.addObserver(
    forName: NSApplication.willTerminateNotification,
    object: nil,
    queue: .main
) { _ in
    savedata_flush_on_background()
}

alicehub_macos_setup_system_fonts()
Rance10Bridge.initializeModifierRuntime()
MacMenuBarController.shared.configure(gameDirectory: gameDir)
alicehub_macos_set_window_ready_callback(windowReadyCBridge)

SDL_SetMainReady()

let engineArgs: [String] = [
    Rance10Paths.appDisplayName,
    "--save-folder", Rance10Paths.saveDir.path,
    "--save-format=rsm",
    gameDir.path,
]

let exitCode = invokeXSystem4(arguments: engineArgs)
savedata_flush_on_background()
exit(exitCode)
