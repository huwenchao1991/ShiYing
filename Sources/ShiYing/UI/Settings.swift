import SwiftUI
import AppKit

final class ShortcutState: ObservableObject {
    @Published var registration: OSStatus = noErr
    @Published var iShotRunning = false
    var notice: String? {
        if registration != noErr {
            return "快捷键被占用或注册失败（\(registration)）。请先释放 ⌥A，再点「重试」。"
        }
        return iShotRunning ? "iShot 正在运行。如果也使用 ⌥A，请先退出 iShot 或更改它的快捷键。" : nil
    }
}

struct SettingsView: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var shortcut: ShortcutState
    let icon: NSImage
    var retry: () -> Void
    var chooseFolder: () -> Void
    var openFolder: () -> Void
    var capture: () -> Void
    @Environment(\.colorScheme) var scheme

    private var cardColor: Color {
        scheme == .dark ? .white.opacity(0.052) : .white.opacity(0.88)
    }
    private var path: String { (prefs.folder.path as NSString).abbreviatingWithTildeInPath }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(nsImage: icon).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("拾影").font(.system(size: 22, weight: .bold))
                    Text("在菜单栏中随时截图").foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    HStack(spacing: 5) {
                        key("⌥ Option")
                        key("A")
                    }
                    Text("全局快捷键").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let hint = shortcut.notice {
                HStack(spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(hint).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if shortcut.registration != noErr {
                        Spacer()
                        Button("重试", action: retry)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(11).background(.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("默认截图方式").fontWeight(.semibold)
                    Spacer()
                    Text("空格切换方式，Esc 取消").font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    ForEach(StartMode.allCases, id: \.self) { mode in
                        modeButton(mode)
                    }
                }
            }
            VStack(spacing: 0) {
                HStack {
                    Label("编辑首选操作", systemImage: "arrow.turn.down.right").labelStyle(RowStyle())
                    Spacer()
                    Picker("编辑首选操作", selection: $prefs.delivery) {
                        ForEach(Delivery.allCases, id: \.self) { item in
                            Text(item.label).tag(item)
                        }
                    }.labelsHidden().frame(width: 175)
                }.frame(height: 48)
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("PNG 默认保存位置", systemImage: "folder").labelStyle(RowStyle())
                        Spacer()
                        Button("恢复默认") { prefs.folder = Preferences.defaultFolder }
                            .buttonStyle(.link).disabled(prefs.folder == Preferences.defaultFolder)
                    }
                    HStack(spacing: 9) {
                        Button(action: openFolder) {
                            HStack(spacing: 7) {
                                Text(path).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).help("在访达中打开 " + path)
                        Button("更改…", action: chooseFolder).controlSize(.large)
                    }
                }.padding(.vertical, 14)
            }.padding(.horizontal, 16)
                .background(cardColor, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary.opacity(0.09)))
            HStack {
                Text("拾影 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.3")  ·  设置会自动保存")
                    .foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button(action: capture) {
                    Label("开始截图", systemImage: "camera.viewfinder").padding(.horizontal, 6)
                }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
        }.padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 22).frame(width: 478)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func key(_ title: String) -> some View {
        Text(title).font(.system(size: 13, weight: .medium, design: .rounded))
            .padding(.horizontal, 9).frame(minWidth: 28, minHeight: 27)
            .background(cardColor, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(.primary.opacity(0.13)))
            .shadow(color: .black.opacity(0.07), radius: 1, y: 1)
    }

    private func modeButton(_ mode: StartMode) -> some View {
        let selected = prefs.mode == mode
        return Button { prefs.mode = mode } label: {
            HStack(spacing: 10) {
                Image(systemName: mode.icon).font(.system(size: 22, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary).frame(width: 28)
                Text(mode.label).fontWeight(.medium)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15)).foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.45))
            }.padding(.horizontal, 15).frame(height: 58).frame(maxWidth: .infinity)
                .background(selected ? Color.accentColor.opacity(0.09) : cardColor, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .stroke(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 1.5 : 1))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct RowStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.icon.foregroundStyle(Color.accentColor).frame(width: 18)
            configuration.title
        }
    }
}

final class ResultModel {
    let shot: Shot
    var copied = false
    var file: URL?
    var warning: String?
    var message: String {
        if copied && file != nil { return "已复制并保存" }
        if copied { return "已复制到剪贴板" }
        if file != nil { return "PNG 已保存" }
        return ""
    }

    init(shot: Shot) { self.shot = shot }
    func deliver(_ delivery: Delivery, prefs: Preferences, board: NSPasteboard = .general) {
        var warnings: [String] = []
        if delivery.copies {
            do { try shot.copy(to: board); copied = true }
            catch { warnings.append("复制失败，请重试。") }
        }
        if delivery.saves {
            do { file = try shot.save(in: prefs.readyFolder()) }
            catch { warnings.append("保存失败，请另存到可写的文件夹。") }
        }
        warning = warnings.isEmpty ? nil : warnings.joined(separator: " ")
    }
}
