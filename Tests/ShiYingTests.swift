import SwiftUI
import AppKit
import Carbon.HIToolbox

@main
@MainActor
struct Tests {
    static var count = 0

    static func check(_ condition: @autoclosure () throws -> Bool, _ description: String) rethrows {
        guard try condition() else { fatalError("FAILED: " + description) }
        count += 1
        print("✓", description)
    }

    static func render<V: View>(_ view: V, name: String, dark: Bool, build: URL) throws -> Data {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.displayIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12))
        host.layoutSubtreeIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = bitmap.representation(using: .png, properties: [:])!
        try data.write(to: build.appendingPathComponent(name + ".png"))
        check(host.fittingSize.width == host.bounds.width && host.fittingSize.height <= host.bounds.height + 1,
              "view fits: \(name) \(host.bounds.size)")
        return data
    }

    static func testKey() {
        let shortcut = ShotHotKey()
        var calls = 0
        shortcut.action = { calls += 1 }
        let status = shortcut.register()
        defer { shortcut.unregister() }
        if status != noErr {
            print("SKIP: global shortcut currently unavailable (\(status))")
            return
        }
        check(status == noErr, "register Option + A")
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        var id = EventHotKeyID(signature: 0x5379696E, id: 1)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetApplicationEventTarget())
        check(calls == 1, "local Carbon event reaches the shortcut handler")
        shortcut.unregister()
        SendEventToEventTarget(event, GetApplicationEventTarget())
        check(calls == 1, "unregister removes event handler")
    }

    // Use a private PNG fixture instead of accessing the user's live desktop.
    static func testSession(_ url: URL, original: Data) throws {
        for mode in StartMode.allCases {
            let process = Process()
            _ = CaptureSession(mode: mode, process: process) { _ in }
            check(process.executableURL?.path == "/usr/sbin/screencapture" &&
                  Array(process.arguments!.dropLast()) == mode.arguments, "system launch arguments: \(mode)")
        }
        func run(_ command: String, _ arguments: [String], mode: StartMode = .region) throws -> Shot? {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: command)
            process.arguments = arguments
            var result: Result<Shot?, Error>?
            let capture = CaptureSession(mode: mode, process: process) { result = $0 }
            let path = URL(fileURLWithPath: process.arguments!.last!).deletingLastPathComponent()
            capture.start()
            defer { capture.stop() }
            let until = Date(timeIntervalSinceNow: 4)
            while result == nil && Date() < until {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
            check(result != nil, "completion fires: " + command)
            check(!FileManager.default.fileExists(atPath: path.path), "session temporary directory removed")
            return try result!.get()
        }
        for mode in StartMode.allCases {
            try check(run("/bin/cp", [url.path], mode: mode)?.data == original, "\(mode) capture returns a readable PNG for the editor")
        }
        try check(run("/usr/bin/false", []) == nil, "cancellation returns no image")
        do {
            _ = try run("/usr/bin/touch", [])
            fatalError("accepted empty image")
        } catch ShotError.invalidImage { check(true, "empty file is handled") }
        do {
            _ = try run("/bin/cp", [url.path + ".missing"])
            fatalError("accepted failed process")
        } catch ShotError.captureFailed { check(true, "child process error reaches the app") }
    }

    static func main() throws {
        _ = NSApplication.shared
        testKey()
        let fileManager = FileManager.default
        let build = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let icon = NSImage(contentsOf: build.appendingPathComponent("AppIcon.icns"))!
        let temporary = build.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let suite = "local.hu.ShiYingTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let prefs = Preferences(store: defaults)
        let board = NSPasteboard.withUniqueName()
        let generalChange = NSPasteboard.general.changeCount
        defer {
            defaults.removePersistentDomain(forName: suite)
            board.releaseGlobally()
            try? fileManager.removeItem(at: temporary)
        }
        check(prefs.mode == .region && prefs.delivery == .copy, "initial capture preferences")
        check(prefs.folder == Preferences.defaultFolder, "initial folder in Pictures")
        check(StartMode.region.arguments.contains("-i") && !StartMode.region.arguments.contains("-W"), "interactive region")
        check(StartMode.window.arguments.contains("-W") && StartMode.window.arguments.contains("-i"), "interactive window with Space switching")
        check(fileManager.isExecutableFile(atPath: "/usr/sbin/screencapture"), "macOS screencapture available")
        try check(CaptureSession.noImage(status: 1, message: "") == nil, "Esc does not modify the prior screenshot")
        try check(CaptureSession.noImage(status: 0, message: "") == nil, "no file after system copy")
        do {
            _ = try CaptureSession.noImage(status: 1, message: "Permission denied")
            fatalError("permission error was suppressed")
        } catch ShotError.permission { check(true, "access error recognized") }
        do {
            _ = try Shot(data: Data([1, 2, 3]))
            fatalError("unexpectedly accepted invalid data")
        } catch ShotError.invalidImage { check(true, "reject non-images") }

        let shortcut = ShortcutState()
        let settings = SettingsView(prefs: prefs, shortcut: shortcut, icon: icon,
                                    retry: {}, chooseFolder: {}, openFolder: {}, capture: {})
        let original = try render(settings, name: "settings", dark: false, build: build)
        try testSession(build.appendingPathComponent("settings.png"), original: original)
        let shot = try Shot(data: original)
        try testEditor(shot, board: board, build: build)
        check(shot.width >= 478 && shot.height > 300, "read full image resolution")
        let directory = temporary.appendingPathComponent("带 空格的截图目录", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        prefs.folder = directory
        // Preferences from older releases can coexist with the editor-only flow.
        defaults.set(true, forKey: "preview")
        defaults.set(17, forKey: "previewSeconds")
        defaults.set(false, forKey: "editFirst")
        prefs.mode = .window
        prefs.delivery = .both
        let roundTrip = Preferences(store: defaults)
        check(roundTrip.folder.path == directory.path && roundTrip.mode == .window &&
              roundTrip.delivery == .both, "preserve folder, mode and delivery alongside legacy preferences")
        shortcut.iShotRunning = true
        _ = try render(settings, name: "settings-dark", dark: true, build: build)
        shortcut.registration = OSStatus(eventHotKeyExistsErr)
        prefs.delivery = .ask
        _ = try render(settings, name: "conflict", dark: false, build: build)
        _ = try prefs.readyFolder()
        let manual = ResultModel(shot: shot)
        manual.deliver(.ask, prefs: prefs, board: board)
        check(!manual.copied && manual.file == nil && board.data(forType: .png) == nil, "manual mode waits without copying or saving")
        let copy = ResultModel(shot: shot)
        copy.deliver(.copy, prefs: prefs, board: board)
        try check(copy.copied && copy.file == nil && fileManager.contentsOfDirectory(atPath: directory.path).isEmpty, "copy only, no saved files")
        check(board.data(forType: .png) == original && board.data(forType: .tiff) != nil, "clipboard contains PNG and TIFF")
        check(NSImage(pasteboard: board) != nil, "paste into AppKit")
        let beforeSave = board.changeCount
        let save = ResultModel(shot: shot)
        save.deliver(.save, prefs: prefs, board: board)
        check(!save.copied && save.file != nil && board.changeCount == beforeSave, "save only, clipboard unchanged")
        try check(Data(contentsOf: save.file!) == original, "saved PNG is byte-identical")
        let both = ResultModel(shot: shot)
        both.deliver(.both, prefs: prefs, board: board)
        check(both.copied && both.file != nil && both.warning == nil, "combined delivery")
        try check(both.file != save.file && Data(contentsOf: both.file!) == original,
                  "same-second filenames do not overwrite")
        let custom = temporary.appendingPathComponent("自定义 文件名.png")
        try shot.saveAs(custom)
        try check(Data(contentsOf: custom) == original && prefs.folder.path == directory.path, "one-off save does not change the default")
        prefs.folder = temporary.appendingPathComponent("removed", isDirectory: true)
        let unavailable = ResultModel(shot: shot)
        unavailable.deliver(.both, prefs: prefs, board: board)
        check(unavailable.file == nil && unavailable.copied && unavailable.warning != nil &&
              !fileManager.fileExists(atPath: prefs.folder.path), "missing folder leaves copy intact and reports save failure")
        let didCopy = ShotNotice(copy)
        let didSave = ShotNotice(save)
        let didBoth = ShotNotice(both)
        let partial = ShotNotice(unavailable)
        let path = (directory.path as NSString).abbreviatingWithTildeInPath
        check(!didCopy.problem && didCopy.title == "截图成功" && didCopy.detail == "已复制到剪贴板", "copy-only notification")
        check(!didSave.problem && didSave.detail == "已保存到「" + path + "」文件夹", "actual destination in saved notification")
        check(!didBoth.problem && didBoth.detail == "已复制到剪贴板且保存到「" + path + "」文件夹", "copy and save notification")
        check(partial.problem && partial.title.contains("保存失败") && partial.detail == "已复制到剪贴板", "partial save failure never claims saved")
        let noCopy = ShotNotice(copied: false, file: custom, warning: "复制失败")
        check(noCopy.title.contains("复制失败") && !noCopy.detail.contains("已复制"), "partial copy failure never claims copied")
        let failed = ShotNotice(copied: false, file: nil, warning: "写入失败")
        check(failed.problem && !failed.title.contains("截图成功") && failed.detail == "写入失败", "failed delivery shows an error")
        let exampleFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("tmp/截图.png")
        let combined = ShotNotice(copied: true, file: exampleFile, warning: nil)
        for (name, result) in [("copy", didCopy), ("save", didSave), ("both", combined), ("partial", partial)] {
            let view = NoticeView(notice: result, icon: icon, open: {}, close: {})
            _ = try render(view, name: "banner-" + name, dark: name == "partial", build: build)
        }
        let banner = ShotBanner()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        banner.show(didCopy, icon: icon, open: {})
        check(banner.visible && front == NSWorkspace.shared.frontmostApplication?.processIdentifier, "banner does not activate app")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.75))
        banner.show(combined, icon: icon, open: {})
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 2.6))
        check(banner.visible, "second screenshot resets banner lifetime")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.95))
        check(!banner.visible, "banner dismisses automatically")
        banner.show(didCopy, icon: icon, open: {})
        banner.hide()
        check(!banner.visible, "banner hidden immediately before next capture")
        check(generalChange == NSPasteboard.general.changeCount, "system clipboard untouched")
        print("Passed \(count) checks")
    }
}
