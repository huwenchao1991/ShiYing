import AppKit
import SwiftUI

enum EditorAction {
    case copy, save, both, saveAs
}

private struct MarkCanvas: NSViewRepresentable {
    @ObservedObject var model: EditorModel
    let startText: () -> Void

    func makeNSView(context: Context) -> DrawingSurface { DrawingSurface(model: model, startText: startText) }
    func updateNSView(_ nsView: DrawingSurface, context: Context) {
        nsView.startText = startText
        nsView.needsDisplay = true
        nsView.window?.invalidateCursorRects(for: nsView)
    }
}

final class DrawingSurface: NSView {
    let model: EditorModel
    var startText: () -> Void
    private var dragging = false
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: model.tool == .text ? .iBeam : .crosshair)
    }

    init(model: EditorModel, startText: @escaping () -> Void) {
        self.model = model
        self.startText = startText
        super.init(frame: .zero)
        setAccessibilityLabel("截图编辑画布")
    }
    required init?(coder: NSCoder) { fatalError() }

    func pixel(at location: CGPoint) -> CGPoint {
        let area = model.bitmap.pixels
        return CGPoint(x: max(0, min(area.width, location.x * area.width / max(bounds.width, 1))),
                       y: max(0, min(area.height, location.y * area.height / max(bounds.height, 1))))
    }

    override func mouseDown(with event: NSEvent) {
        model.error = nil
        let p = pixel(at: convert(event.locationInWindow, from: nil))
        if model.tool == .text {
            model.textAnchor = p
            startText()
            return
        }
        window?.makeFirstResponder(self)
        if event.clickCount == 2, let crop = model.crop, crop.rect.contains(p) {
            model.commit()
            return
        }
        dragging = true
        model.draft = model.make(tool: model.tool, point: p)
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging, let mark = model.draft, let start = mark.points.first else { return }
        var p = pixel(at: convert(event.locationInWindow, from: nil))
        if event.modifierFlags.contains(.shift), mark.tool == .box || mark.tool == .oval {
            let side = min(abs(p.x - start.x), abs(p.y - start.y))
            p.x = start.x + (p.x >= start.x ? side : -side)
            p.y = start.y + (p.y >= start.y ? side : -side)
        }
        if mark.tool == .pen {
            if mark.points.last != p { model.draft?.points.append(p) }
        } else {
            model.draft?.points = [start, p]
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        mouseDragged(with: event)
        dragging = false
        guard let mark = model.draft, mark.useful else { model.draft = nil; return }
        if mark.tool != .crop { model.commit() }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let image = model.bitmap
        let area = image.pixels
        let scale = max(0.001, bounds.width / area.width)
        ctx.saveGState()
        ctx.scaleBy(x: scale, y: bounds.height / area.height)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: area.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = scale >= 2 ? .none : .high
        ctx.draw(image, in: area)
        ctx.restoreGState()
        if let mark = model.draft {
            if mark.tool == .crop || mark.tool == .mosaic {
                let rect = mark.rect
                if mark.tool == .crop {
                    let shade = NSBezierPath(rect: area)
                    shade.appendRect(rect)
                    shade.windingRule = .evenOdd
                    NSColor.black.withAlphaComponent(0.48).setFill()
                    shade.fill()
                    let grid = NSBezierPath()
                    for t in [CGFloat(1)/3, CGFloat(2)/3] {
                        let x = rect.minX + rect.width*t, y = rect.minY + rect.height*t
                        grid.move(to: CGPoint(x: x, y: rect.minY))
                        grid.line(to: CGPoint(x: x, y: rect.maxY))
                        grid.move(to: CGPoint(x: rect.minX, y: y))
                        grid.line(to: CGPoint(x: rect.maxX, y: y))
                    }
                    grid.lineWidth = 0.75 / scale
                    NSColor.white.withAlphaComponent(0.72).setStroke()
                    grid.stroke()
                } else {
                    (mark.solid ? NSColor.black : NSColor.controlAccentColor.withAlphaComponent(0.26)).setFill()
                    NSBezierPath(rect: rect).fill()
                }
                ctx.setLineWidth(3 / scale)
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.4).cgColor)
                ctx.stroke(rect)
                ctx.setLineWidth(1.5 / scale)
                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.stroke(rect)
                if mark.tool == .crop {
                    for x in [rect.minX, rect.maxX] {
                        for y in [rect.minY, rect.maxY] {
                            ctx.setFillColor(NSColor.white.cgColor)
                            ctx.fill(CGRect(x: x - 3 / scale, y: y - 3 / scale, width: 6 / scale, height: 6 / scale))
                        }
                    }
                }
            } else {
                mark.draw(in: area)
            }
        }
        if let text = model.textMark {
            text.draw(in: area)
        } else if let point = model.textAnchor {
            ctx.setFillColor(Ink.palette[model.tone].color.cgColor)
            ctx.fill(CGRect(x: point.x, y: point.y, width: 2 / scale, height: 24 / scale))
        }
        ctx.restoreGState()
    }
}

struct ShotEditorView: View {
    @ObservedObject var model: EditorModel
    let delivery: Delivery
    let output: (EditorAction) -> Void
    let cancel: () -> Void
    @FocusState private var typing: Bool
    @Environment(\.colorScheme) private var scheme

    private var toolbar: some View {
        HStack(spacing: 5) {
            ForEach(EditTool.allCases, id: \.self) { tool in
                let selected = model.tool == tool
                Button {
                    model.select(tool)
                    typing = model.tool == .text
                } label: {
                    HStack(spacing: 6) {
                        if tool == .text {
                            Text("T").font(.system(size: 18, weight: .semibold, design: .serif))
                        } else {
                            Image(systemName: tool.symbol).font(.system(size: 15, weight: .medium))
                        }
                        Text(tool.rawValue).fontWeight(selected ? .semibold : .regular)
                    }.padding(.horizontal, 10).frame(height: 32)
                        .foregroundStyle(selected ? Color.accentColor : Color.primary)
                        .background(selected ? Color.accentColor.opacity(0.12) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(tool.hint)
                    .accessibilityLabel(tool.rawValue).accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 5)
            HStack(spacing: 10) {
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!model.canUndo).help("撤销 ⌘Z").accessibilityLabel("撤销")
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!model.canRedo).help("重做 ⇧⌘Z").accessibilityLabel("重做")
                Divider().frame(height: 17)
                Button("还原") { model.perform(nil) }
                    .disabled(!model.hasChanges).help("还原原图，操作可撤销")
            }.font(.system(size: 14, weight: .medium)).buttonStyle(.borderless)
        }.padding(.horizontal, 16).frame(height: 52)
    }

    private var swatches: some View {
        HStack(spacing: 10) {
            ForEach(Ink.palette.indices, id: \.self) { index in
                let ink = Ink.palette[index]
                Button { model.tone = index } label: {
                    Circle().fill(Color(nsColor: ink.color)).frame(width: 17, height: 17)
                        .overlay(Circle().strokeBorder(.black.opacity(0.14), lineWidth: 0.8))
                        .overlay(Circle().stroke(model.tone == index ? Color.primary.opacity(0.8) : .clear,
                                                 lineWidth: 1.6).padding(-3))
                }.buttonStyle(.plain).help(ink.label).accessibilityLabel(ink.label)
                    .accessibilityAddTraits(model.tone == index ? .isSelected : [])
            }
        }
    }

    private func sizes(_ title: String, _ labels: [String], _ selection: Binding<Int>) -> some View {
        HStack(spacing: 9) {
            Text(title).foregroundStyle(.secondary)
            Picker(title, selection: selection) {
                ForEach(labels.indices, id: \.self) { Text(labels[$0]).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).frame(width: labels.count == 4 ? 200 : 124)
        }
    }

    private var options: some View {
        HStack(spacing: 16) {
            switch model.tool {
            case .crop:
                if let pending = model.crop, pending.useful {
                    Text("\(Int(pending.rect.integral.width)) × \(Int(pending.rect.integral.height)) px")
                        .monospacedDigit().fontWeight(.medium)
                    Spacer()
                    Text("重新拖动可更改选区").foregroundStyle(.secondary)
                    Button("取消选区") { model.clearDraft() }
                    Button("应用裁剪") { model.commit() }.buttonStyle(.borderedProminent)
                } else {
                    Text("拖动选择保留的区域，再按回车键裁剪。").foregroundStyle(.secondary)
                    Spacer()
                }
            case .mosaic:
                sizes("遮挡方式", ["小", "中", "大", "涂黑"], $model.block)
                Spacer()
                Text(model.block == 3 ? "拖动选择要完全遮挡的区域" : "拖动打码，敏感信息建议使用涂黑")
                    .foregroundStyle(.secondary)
            case .text:
                swatches
                Divider().frame(height: 16)
                sizes("字号", ["小", "中", "大"], $model.font)
                TextField("输入文字，点按图片定位", text: $model.input)
                    .focused($typing).textFieldStyle(.roundedBorder)
                    .onSubmit { if model.commit() { typing = false } }
                Button("添加") { if model.commit() { typing = false } }
                    .disabled(model.textMark == nil)
            default:
                swatches
                Divider().frame(height: 16)
                sizes("线条", ["细", "中", "粗"], $model.thickness)
                Spacer()
                Text(model.tool.hint).foregroundStyle(.secondary)
            }
        }.font(.callout).padding(.horizontal, 22).frame(height: 44)
            .background(.primary.opacity(scheme == .dark ? 0.035 : 0.022))
    }

    private var workspace: some View {
        GeometryReader { geo in
            let width = CGFloat(model.bitmap.width)
            let height = CGFloat(model.bitmap.height)
            let fit = max(0.001, min(1, (geo.size.width - 56) / width, (geo.size.height - 56) / height))
            let scale = fit * model.zoom
            ScrollView([.horizontal, .vertical]) {
                MarkCanvas(model: model, startText: { typing = true })
                    .frame(width: width * scale, height: height * scale)
                    .background(.white)
                    .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                    .padding(26)
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }
            .background(Color(nsColor: scheme == .dark ? NSColor(white: 0.095, alpha: 1)
                                  : NSColor(srgbRed: 0.909, green: 0.921, blue: 0.941, alpha: 1)))
            .onChange(of: scale, initial: true) { _, value in model.scale = value }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text("\(model.bitmap.width) × \(model.bitmap.height) px").monospacedDigit()
                .foregroundStyle(.secondary).font(.callout)
            Divider().frame(height: 16)
            HStack(spacing: 9) {
                Button { model.zoom = max(0.5, model.zoom / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                    .disabled(model.zoom <= 0.51).help("缩小").accessibilityLabel("缩小")
                Button { model.zoom = 1 } label: {
                    Text("\(Int((model.scale * 100).rounded()))%").monospacedDigit().frame(minWidth: 42)
                }.help("适应窗口")
                Button { model.zoom = min(12, model.zoom * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                    .disabled(model.zoom >= 12).help("放大").accessibilityLabel("放大")
            }.buttonStyle(.borderless)
            Spacer()
            Button("取消", action: cancel)
            Button("另存为…") { output(.saveAs) }.help("另存为 PNG ⇧⌘S")
            if delivery != .copy && delivery != .ask {
                Button("复制") { output(.copy) }.help("复制 ⌘C")
            }
            if delivery != .save {
                Button("保存 PNG") { output(.save) }.help("保存到默认文件夹 ⌘S")
            }
            Button {
                output(delivery == .both ? .both : delivery == .save ? .save : .copy)
            } label: {
                Label(delivery == .both ? "复制并保存" : delivery == .save ? "保存 PNG" : "复制",
                      systemImage: delivery == .save ? "arrow.down.to.line" : "doc.on.doc")
                    .padding(.horizontal, 3)
            }.buttonStyle(.borderedProminent)
        }.controlSize(.large).padding(.horizontal, 18).frame(height: 58)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            options
            Divider()
            workspace
            if let message = model.error {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    .padding(.vertical, 6).padding(.horizontal, 12)
            }
            Divider()
            footer
        }.background(Color(nsColor: .windowBackgroundColor))
    }
}

final class EditorWindow: NSWindow {
    var editor: EditorModel?
    var output: ((EditorAction) -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        let typing = firstResponder is NSTextView
        let character = event.charactersIgnoringModifiers?.lowercased()
        if flags.contains(.command) && !flags.contains(.control) && !flags.contains(.option) {
            if character == "s" { output?(flags.contains(.shift) ? .saveAs : .save); return true }
            if character == "w" { performClose(nil); return true }
            if !typing && character == "c" { output?(.copy); return true }
            if !typing && character == "z" {
                if flags.contains(.shift) { editor.redo() } else { editor.undo() }
                return true
            }
        }
        if !typing && flags.isEmpty && event.keyCode == 36 && editor.crop != nil {
            editor.commit()
            return true
        }
        if !typing && event.keyCode == 53 {
            if editor.draft != nil || editor.textAnchor != nil { editor.clearDraft() }
            else { performClose(nil) }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
