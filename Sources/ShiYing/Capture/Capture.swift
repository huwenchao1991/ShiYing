import AppKit
import UniformTypeIdentifiers

enum StartMode: String, CaseIterable {
    case region, window
    var label: String { self == .region ? "框选区域" : "选取窗口" }
    var icon: String { self == .region ? "viewfinder" : "macwindow" }
    var arguments: [String] {
        var flags = ["-i", "-x", "-o", "-t", "png"]
        if self == .window { flags.append("-W") }
        return flags
    }
}

enum Delivery: String, CaseIterable {
    case copy, save, both, ask
    var label: String {
        switch self {
        case .copy: return "复制到剪贴板"
        case .save: return "保存为 PNG"
        case .both: return "复制并保存 PNG"
        case .ask:  return "每次手动选择"
        }
    }
    var copies: Bool { self == .copy || self == .both }
    var saves: Bool { self == .save || self == .both }
}

final class Preferences: ObservableObject {
    private let store: UserDefaults
    static let defaultFolder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("拾影", isDirectory: true)
    @Published var mode: StartMode { didSet { store.set(mode.rawValue, forKey: "mode") } }
    @Published var delivery: Delivery { didSet { store.set(delivery.rawValue, forKey: "delivery") } }
    @Published var folder: URL { didSet { store.set(folder.path, forKey: "folder") } }

    init(store: UserDefaults = .standard) {
        self.store = store
        mode = StartMode(rawValue: store.string(forKey: "mode") ?? "") ?? .region
        delivery = Delivery(rawValue: store.string(forKey: "delivery") ?? "") ?? .copy
        folder = store.string(forKey: "folder").flatMap {
            $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil
        } ?? Self.defaultFolder
    }

    func readyFolder() throws -> URL {
        if folder.standardizedFileURL == Self.defaultFolder.standardizedFileURL {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
            throw ShotError.folderMissing
        }
        return folder
    }
}

enum ShotError: LocalizedError {
    case permission, captureFailed, invalidImage, folderMissing, noFreeName, clipboard
    var errorDescription: String? {
        switch self {
        case .permission: return "请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中允许拾影。若升级后开关已开启仍无法截图，请移除列表里的旧拾影，点「＋」重新添加「应用程序」中的拾影，再退出并重新打开。"
        case .captureFailed: return "未能截取屏幕。请关闭其他截图工具后重试。"
        case .invalidImage: return "未收到有效的 PNG 图片，请重新截图。"
        case .folderMissing: return "保存文件夹不可用，请重新选择位置。"
        case .noFreeName: return "同名图片过多，请另存为其他文件名。"
        case .clipboard: return "暂时无法写入剪贴板，请重试或将图片另存为 PNG。"
        }
    }
}

/// Keep the original PNG byte-for-byte and decode the bitmap for editing.
struct Shot {
    let data: Data
    let bitmap: CGImage
    let width: Int
    let height: Int
    let name: String

    init(data: Data, date: Date = Date()) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              (CGImageSourceGetType(source) as String?) == UTType.png.identifier,
              CGImageSourceGetStatus(source) == .statusComplete,
              let bitmap = CGImageSourceCreateImageAtIndex(source, 0, nil),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { throw ShotError.invalidImage }
        self.data = data
        self.bitmap = bitmap
        width = bitmap.width
        height = bitmap.height
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd_HH.mm.ss"
        name = "拾影_\(format.string(from: date))"
    }

    func copy(to board: NSPasteboard = .general) throws {
        let item = NSPasteboardItem()
        guard item.setData(data, forType: .png) else { throw ShotError.clipboard }
        // Also offer TIFF to applications that only accept the classic Cocoa format.
        item.setDataProvider(TIFFProvider(png: data), forTypes: [.tiff])
        board.clearContents()
        guard board.writeObjects([item]) else { throw ShotError.clipboard }
    }

    func save(in folder: URL) throws -> URL {
        for i in 1...9999 {
            let suffix = i == 1 ? "" : "_\(i)"
            let url = folder.appendingPathComponent(name + suffix + ".png")
            do {
                try data.write(to: url, options: .withoutOverwriting)
                return url
            } catch CocoaError.fileWriteFileExists { continue }
        }
        throw ShotError.noFreeName
    }

    func saveAs(_ url: URL) throws {
        // Only used after NSSavePanel has handled overwrite confirmation.
        try data.write(to: url, options: .atomic)
    }
}

/// Defer decoding large Retina images until a paste target actually asks for TIFF.
private final class TIFFProvider: NSObject, NSPasteboardItemDataProvider {
    let png: Data
    init(png: Data) { self.png = png }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if type == .tiff, let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
    }
}

/// Let the system handle display scale, Space switching, Esc, and window isolation.
final class CaptureSession {
    private let task: Process
    private let directory: URL
    private let file: URL
    private let errors = Pipe()
    private var stopped = false
    private let completion: (Result<Shot?, Error>) -> Void

    init(mode: StartMode, process: Process = Process(), completion: @escaping (Result<Shot?, Error>) -> Void) {
        task = process
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShiYing-" + UUID().uuidString, isDirectory: true)
        file = directory.appendingPathComponent("capture.png")
        self.completion = completion
        if task.executableURL == nil {
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = mode.arguments
        }
        task.arguments = (task.arguments ?? []) + [file.path]
        task.standardError = errors
        task.standardOutput = FileHandle.nullDevice
    }

    func start() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            task.terminationHandler = { [weak self] _ in
                DispatchQueue.main.async { self?.finish() }
            }
            try task.run()
        } catch {
            cleanUp()
            completion(.failure(error))
        }
    }

    func stop() {
        stopped = true
        if task.isRunning { task.terminate() }
        cleanUp()
    }

    private func cleanUp() { try? FileManager.default.removeItem(at: directory) }

    private func finish() {
        guard !stopped else { return }
        let result: Result<Shot?, Error> = Result {
            defer { cleanUp() }
            if FileManager.default.fileExists(atPath: file.path) {
                return try Shot(data: Data(contentsOf: file))
            }
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return try Self.noImage(status: task.terminationStatus, message: message)
        }
        completion(result)
    }

    static func noImage(status: Int32, message: String) throws -> Shot? {
        let error = message.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if ["permission", "denied", "not authorized", "could not create image", "not permitted", "权限", "無法建立影像", "无法创建图像", "未获授权"]
            .contains(where: error.contains) { throw ShotError.permission }
        // Escape and Control-click (native copy) both leave no PNG on disk.
        if status == 0 || error.contains("cancel") || error.contains("取消") || (status == 1 && error.isEmpty) { return nil }
        throw ShotError.captureFailed
    }
}
