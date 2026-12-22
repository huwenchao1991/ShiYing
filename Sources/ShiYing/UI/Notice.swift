import AppKit
import SwiftUI

/// The message reflects the results of this capture, including partial successes.
struct ShotNotice {
    static let seconds = 3
    let title: String
    let detail: String
    let problem: Bool

    init(copied: Bool, file: URL?, warning: String?) {
        problem = warning != nil || (!copied && file == nil)
        if let file {
            let folder = (file.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            title = problem ? "截图成功，复制失败" : "截图成功"
            detail = (copied ? "已复制到剪贴板且保存到" : "已保存到") + "「\(folder)」文件夹"
        } else if copied {
            title = problem ? "截图成功，保存失败" : "截图成功"
            detail = "已复制到剪贴板"
        } else {
            title = "截图已完成，操作未成功"
            detail = warning ?? "点按通知可重新选择操作。"
        }
    }

    init(_ model: ResultModel) {
        self.init(copied: model.copied, file: model.file, warning: model.warning)
    }
}

struct NoticeView: View {
    let notice: ShotNotice
    let icon: NSImage
    let open: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(nsImage: icon).resizable().frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Image(systemName: notice.problem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(notice.problem ? Color.orange : Color.green)
                            Text(notice.title).fontWeight(.semibold)
                        }
                        Text(notice.detail).font(.system(size: 13))
                            .lineLimit(3).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("编辑上次截图")
            Button(action: close) {
                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.hierarchical)
                    .font(.system(size: 15)).foregroundStyle(.secondary)
            }.buttonStyle(.plain).accessibilityLabel("关闭通知")
        }.padding(13).frame(width: 368)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.12)))
    }
}

/// Non-activating banner; never moves keyboard focus away from the paste target.
@MainActor
final class ShotBanner {
    private var panel: NSPanel?
    private var timer: Timer?
    var visible: Bool { panel?.isVisible == true }

    func show(_ notice: ShotNotice, icon: NSImage, open: @escaping () -> Void) {
        hide()
        let view = NoticeView(notice: notice, icon: icon, open: { [weak self] in
            self?.hide()
            open()
        }, close: { [weak self] in self?.hide() })
        let host = NoticeHost(rootView: view)
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.becomesKeyOnlyIfNeeded = true
        window.isReleasedWhenClosed = false
        window.level = .statusBar
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        window.contentView = host
        let cursor = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) ?? NSScreen.main {
            let area = screen.visibleFrame
            window.setFrameTopLeftPoint(NSPoint(x: area.maxX - window.frame.width - 14, y: area.maxY - 14))
        }
        panel = window
        #if SHIYING_TESTS
        // Exercise the real window timer without putting simulated results on the user's screen.
        window.setFrameOrigin(NSPoint(x: -50000, y: -50000))
        #endif
        window.orderFrontRegardless()
        let timer = Timer(timeInterval: TimeInterval(ShotNotice.seconds), repeats: false) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let self, let window, self.panel === window else { return }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.16
                    window.animator().alphaValue = 0
                } completionHandler: { [weak self, weak window] in
                    DispatchQueue.main.async {
                        guard let self, let window, self.panel === window else { return }
                        self.hide()
                    }
                }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

private final class NoticeHost: NSHostingView<NoticeView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
