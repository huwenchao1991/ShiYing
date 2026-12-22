import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
enum ShiYing {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let prefs = Preferences()
    private let shortcut = ShortcutState()
    private let key = ShotHotKey()
    private var status: NSStatusItem!
    private var settings: NSWindow?
    private var session: CaptureSession?
    private var last: Shot?
    private let banner = ShotBanner()
    private var editorWindow: EditorWindow?
    private var busy = false
    private var capturing = false
    private var retryTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "viewfinder.circle", accessibilityDescription: "拾影")
            ?? NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "拾影")
        status.button?.toolTip = "拾影 · 截图  ⌥A"
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        status.menu = menu
        installEditMenu()
        #if SHIYING_UI_TEST
        // Isolated UI fixture. No global keyboard registration or access to the user's screen.
        prefs.delivery = .ask
        prefs.folder = Bundle.main.bundleURL.deletingLastPathComponent()
        applicationListChanged()
        showSettings()
        return
        #else
        key.action = { [weak self] in
            guard let self else { return }
            self.capture(self.prefs.mode)
        }
        registerShortcut()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(applicationListChanged), name: name, object: nil)
        }
        if !UserDefaults.standard.bool(forKey: "introShown") || shortcut.registration != noErr {
            showSettings()
            UserDefaults.standard.set(true, forKey: "introShown")
        }
        // Only the explicit migration launch asks for access. Normal upgrades
        // neither reset privacy settings nor present an authorization prompt.
        if CommandLine.arguments.contains("--request-screen-access") {
            DispatchQueue.main.async {
                guard !CGPreflightScreenCaptureAccess() else { return }
                NSApp.activate(ignoringOtherApps: true)
                _ = CGRequestScreenCaptureAccess()
            }
        }
        #endif
    }

    // Native save and folder dialogs need standard text editing shortcuts in an agent app.
    private func installEditMenu() {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "退出拾影", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = app
        let edit = NSMenu(title: "编辑")
        for (name, action, key) in [("剪切", #selector(NSText.cut(_:)), "x"),
                                     ("复制", #selector(NSText.copy(_:)), "c"),
                                     ("粘贴", #selector(NSText.paste(_:)), "v"),
                                     ("全选", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: name, action: action, keyEquivalent: key)
        }
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = main
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let editorWindow { editorWindow.makeKeyAndOrderFront(nil); return true }
        showSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        banner.hide()
        session?.stop()
        key.unregister()
        retryTimer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func applicationListChanged() {
        let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "cn.better365.ishot").isEmpty
        if isRunning != shortcut.iShotRunning {
            shortcut.iShotRunning = isRunning
            updateSettingsSize()
        }
    }

    private func registerShortcut() {
        let result = key.register()
        if result != shortcut.registration {
            shortcut.registration = result
            updateSettingsSize()
        }
        applicationListChanged()
        if result != noErr && retryTimer == nil {
            retryTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.registerShortcut() }
            }
        } else if result == noErr {
            retryTimer?.invalidate()
            retryTimer = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func entry(_ name: String, _ symbol: String, _ action: Selector, _ enabled: Bool = true) -> NSMenuItem {
            let item = NSMenuItem(title: name, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.isEnabled = enabled
            menu.addItem(item)
            return item
        }
        for mode in StartMode.allCases {
            let item = entry(mode.label, mode.icon, mode == .region ? #selector(region) : #selector(windowShot), !busy && !capturing)
            if mode == prefs.mode && shortcut.registration == noErr {
                item.keyEquivalent = "a"
                item.keyEquivalentModifierMask = [.option]
            }
        }
        if shortcut.registration != noErr {
            _ = entry("快捷键不可用，查看设置…", "exclamationmark.triangle", #selector(showSettings))
        }
        menu.addItem(.separator())
        _ = entry("编辑上次截图…", "pencil", #selector(editLast), last != nil && !busy && !capturing)
        _ = entry("编辑 PNG 图片…", "photo.badge.plus", #selector(openPNG), !busy && !capturing)
        if last != nil {
            _ = entry("清除上次截图", "trash", #selector(forget), !busy && !capturing)
        }
        _ = entry("打开保存文件夹", "folder", #selector(openFolder))
        menu.addItem(.separator())
        _ = entry("设置…", "gearshape", #selector(showSettings), !busy && !capturing)
        _ = entry("检查截图权限…", "lock.shield", #selector(checkPermission), !busy && !capturing)
        _ = entry("退出拾影", "power", #selector(quit))
    }

    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func region() { capture(.region) }
    @objc private func windowShot() { capture(.window) }
    @objc private func forget() { banner.hide(); last = nil }

    @objc private func checkPermission() {
        guard !busy && !capturing else { return }
        busy = true
        NSApp.activate(ignoringOtherApps: true)
        if CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() {
            let alert = NSAlert()
            alert.messageText = "已获得截图权限"
            alert.informativeText = "按 ⌥A 即可开始截图。"
            alert.addButton(withTitle: "好")
            alert.runModal()
            busy = false
        } else {
            showError(ShotError.permission)
        }
    }

    @objc private func showSettings() {
        guard !busy, !capturing else { return }
        if settings == nil {
            let view = SettingsView(prefs: prefs, shortcut: shortcut, icon: NSApp.applicationIconImage,
                retry: { [weak self] in self?.registerShortcut() },
                chooseFolder: { [weak self] in self?.chooseFolder() },
                openFolder: { [weak self] in self?.openFolder() },
                capture: { [weak self] in
                    guard let self else { return }
                    self.capture(self.prefs.mode)
                })
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "拾影设置"
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.moveToActiveSpace]
            window.contentView = host
            window.center()
            settings = window
        }
        updateSettingsSize()
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    private func updateSettingsSize() {
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.settings, let content = window.contentView else { return }
            window.setContentSize(content.fittingSize)
        }
    }

    @objc private func openFolder() {
        do {
            let url = try prefs.readyFolder()
            if !NSWorkspace.shared.open(url) { throw ShotError.folderMissing }
        } catch {
            showError(error)
        }
    }

    private func chooseFolder() {
        guard !busy, let settings else { return }
        busy = true
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = true
        dialog.canChooseFiles = false
        dialog.canCreateDirectories = true
        dialog.allowsMultipleSelection = false
        dialog.message = "选择 PNG 默认保存文件夹"
        dialog.prompt = "选择"
        dialog.directoryURL = prefs.folder
        dialog.beginSheetModal(for: settings) { [weak self] response in
            if response == .OK, let url = dialog.url { self?.prefs.folder = url }
            self?.busy = false
        }
    }

    private func capture(_ mode: StartMode) {
        if let editorWindow {
            NSApp.activate(ignoringOtherApps: true)
            editorWindow.makeKeyAndOrderFront(nil)
            editorWindow.editor?.error = "请先完成或取消当前编辑，再截取新图片。"
            return
        }
        guard !capturing, !busy else { return }
        capturing = true
        let fromSettings = settings?.isVisible == true
        banner.hide()
        settings?.orderOut(nil)
        if NSApp.isActive { NSApp.hide(nil) }
        // Let the menu, notification and settings window disappear before capture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            let process = Process()
            #if SHIYING_UI_TEST
            process.executableURL = URL(fileURLWithPath: "/bin/cp")
            process.arguments = [Bundle.main.url(forResource: "fixture", withExtension: "png")!.path]
            #endif
            let job = CaptureSession(mode: mode, process: process) { [weak self] result in
                guard let self else { return }
                self.session = nil
                self.capturing = false
                if NSApp.isHidden { NSApp.unhideWithoutActivation() }
                switch result {
                case .success(let shot?):
                    self.last = shot
                    self.openEditor(shot)
                case .success(nil):
                    if fromSettings { self.showSettings() }
                case .failure(let error):
                    self.showError(error)
                }
            }
            self.session = job
            job.start()
        }
    }

    private func showError(_ error: Error) {
        busy = true
        defer { busy = false }
        let alert = NSAlert()
        alert.messageText = "拾影"
        alert.informativeText = error.localizedDescription
        if case ShotError.permission = error {
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "取消")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
            }
        } else {
            alert.addButton(withTitle: "好")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    private func presentResult(_ result: ResultModel) {
        last = result.shot
        banner.show(ShotNotice(result), icon: NSApp.applicationIconImage) { [weak self] in
            self?.editLast()
        }
    }

    private func chooseSaveLocation(for model: ResultModel) -> Bool {
        let dialog = NSSavePanel()
        dialog.title = "将截图另存为 PNG"
        dialog.nameFieldStringValue = model.shot.name + ".png"
        dialog.directoryURL = (try? prefs.readyFolder()) ?? FileManager.default.homeDirectoryForCurrentUser
        dialog.allowedContentTypes = [.png]
        dialog.allowsOtherFileTypes = false
        dialog.canCreateDirectories = true
        dialog.isExtensionHidden = false
        let remember = NSButton(checkboxWithTitle: "将此文件夹设为默认保存位置", target: nil, action: nil)
        remember.sizeToFit()
        dialog.accessoryView = remember
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .OK, let url = dialog.url else { return false }
        do {
            try model.shot.saveAs(url)
            model.file = url
            model.warning = nil
            if remember.state == .on { prefs.folder = url.deletingLastPathComponent() }
        } catch { model.warning = "写入失败，请尝试其他文件夹。" }
        return true
    }

    @objc private func editLast() {
        guard let last, !busy, !capturing else { return }
        openEditor(last)
    }

    @objc private func openPNG() {
        guard !busy, !capturing else { return }
        busy = true
        let dialog = NSOpenPanel()
        dialog.allowedContentTypes = [.png]
        dialog.allowsMultipleSelection = false
        dialog.canChooseDirectories = false
        dialog.prompt = "编辑"
        dialog.directoryURL = prefs.folder
        NSApp.activate(ignoringOtherApps: true)
        let answer = dialog.runModal()
        busy = false
        guard answer == .OK, let url = dialog.url else { return }
        do { openEditor(try Shot(data: Data(contentsOf: url))) }
        catch { showError(error) }
    }

    private func openEditor(_ shot: Shot) {
        busy = true
        banner.hide()
        let model = EditorModel(shot)
        let action: (EditorAction) -> Void = { [weak self] operation in self?.finishEdit(operation) }
        let view = ShotEditorView(model: model, delivery: prefs.delivery, output: action,
            cancel: { [weak self] in self?.editorWindow?.performClose(nil) })
        let available = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1200, height: 860)
        let frame = NSRect(x: 0, y: 0, width: min(1080, available.width * 0.88),
                           height: min(792, available.height * 0.86))
        let window = EditorWindow(contentRect: frame,
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "编辑截图"
        window.isReleasedWhenClosed = false
        window.minSize = CGSize(width: 802, height: 450)
        window.editor = model
        window.output = action
        window.delegate = self
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        window.center()
        window.setFrameAutosaveName("ShiYingEditor")
        editorWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func finishEdit(_ action: EditorAction) {
        guard let window = editorWindow, let editor = window.editor else { return }
        do {
            guard let shot = try editor.finish() else { return }
            let result = ResultModel(shot: shot)
            switch action {
            case .copy: result.deliver(.copy, prefs: prefs)
            case .save: result.deliver(.save, prefs: prefs)
            case .both: result.deliver(.both, prefs: prefs)
            case .saveAs: guard chooseSaveLocation(for: result) else { return }
            }
            if let warning = result.warning {
                editor.error = (result.copied || result.file != nil ? result.message + "。" : "") + warning
                return
            }
            window.close()
            presentResult(result)
        } catch { editor.error = error.localizedDescription }
    }

    private func confirmDiscard() -> Bool {
        guard editorWindow?.editor?.hasChanges == true else { return true }
        let alert = NSAlert()
        alert.messageText = "放弃本次编辑？"
        alert.informativeText = "未保存的标注和裁剪将丢失，原图不受影响。"
        alert.addButton(withTitle: "继续编辑")
        alert.addButton(withTitle: "放弃编辑")
        return alert.runModal() == .alertSecondButtonReturn
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { confirmDiscard() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        confirmDiscard() ? .terminateNow : .terminateCancel
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? EditorWindow, window === editorWindow else { return }
        window.delegate = nil
        editorWindow = nil
        busy = false
        if settings?.isVisible != true {
            NSApp.hide(nil)
            NSApp.unhideWithoutActivation()
        }
    }
}
