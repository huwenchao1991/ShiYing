import AppKit
import Combine
import UniformTypeIdentifiers

enum EditTool: String, CaseIterable {
    case arrow = "箭头", box = "方框", oval = "椭圆", pen = "画笔", text = "文字", mosaic = "马赛克", crop = "裁剪"
    var symbol: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .box: return "rectangle"
        case .oval: return "oval"
        case .pen: return "pencil.tip"
        case .text: return "text.cursor"
        case .mosaic: return "square.grid.3x3.fill"
        case .crop: return "crop"
        }
    }
    var hint: String {
        switch self {
        case .arrow: return "从起点拖向要指出的位置"
        case .box, .oval: return "拖动绘制，按住 Shift 等比绘制"
        case .pen: return "按住鼠标自由绘制"
        case .text: return "点按图片放置文字，回车确认"
        case .mosaic: return "拖选要打码的区域"
        case .crop: return "拖选保留区域，回车确认"
        }
    }
}

struct Ink {
    let label: String
    let color: NSColor
    static let palette = [
        Ink(label: "红色", color: NSColor(srgbRed: 0.98, green: 0.19, blue: 0.20, alpha: 1)),
        Ink(label: "橙色", color: NSColor(srgbRed: 1, green: 0.53, blue: 0.02, alpha: 1)),
        Ink(label: "黄色", color: NSColor(srgbRed: 1, green: 0.85, blue: 0.05, alpha: 1)),
        Ink(label: "绿色", color: NSColor(srgbRed: 0.09, green: 0.74, blue: 0.39, alpha: 1)),
        Ink(label: "蓝色", color: NSColor(srgbRed: 0.06, green: 0.45, blue: 1, alpha: 1)),
        Ink(label: "紫色", color: NSColor(srgbRed: 0.61, green: 0.28, blue: 0.96, alpha: 1)),
        Ink(label: "白色", color: .white), Ink(label: "黑色", color: .black)
    ]
}

extension CGImage {
    var pixels: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

    func png() throws -> Data {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw ShotError.invalidImage }
        CGImageDestinationAddImage(writer, self, nil)
        guard CGImageDestinationFinalize(writer) else { throw ShotError.invalidImage }
        return data as Data
    }
}

/// All mark coordinates and sizes live in the current bitmap's top-left pixel space.
/// The canvas and the full-resolution export use the same drawing code.
struct Mark {
    var tool: EditTool
    var points: [CGPoint]
    var color: NSColor
    var width: CGFloat
    var text = ""
    var solid = false

    var rect: CGRect {
        guard let start = points.first, let end = points.last else { return .zero }
        return CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                      width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    var useful: Bool {
        switch tool {
        case .text: return !points.isEmpty && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .arrow: return hypot(rect.width, rect.height) >= 2
        case .pen: return !points.isEmpty
        default: return rect.width >= 1 && rect.height >= 1
        }
    }

    func draw(in bounds: CGRect) {
        guard let first = points.first, let end = points.last else { return }
        color.setStroke()
        color.setFill()
        let path: NSBezierPath
        switch tool {
        case .crop, .mosaic: return
        case .box: path = NSBezierPath(rect: rect)
        case .oval: path = NSBezierPath(ovalIn: rect)
        case .arrow:
            let dx = end.x - first.x, dy = end.y - first.y
            let length = hypot(dx, dy)
            guard length > 0 else { return }
            let head = min(length * 0.62, width * 4.4)
            let x = dx / length, y = dy / length
            let base = CGPoint(x: end.x - x * head, y: end.y - y * head)
            let wing = head * 0.52
            let tip = NSBezierPath()
            tip.move(to: end)
            tip.line(to: CGPoint(x: base.x - wing * y, y: base.y + wing * x))
            tip.line(to: CGPoint(x: base.x + wing * y, y: base.y - wing * x))
            tip.close()
            tip.fill()
            path = NSBezierPath()
            path.move(to: first)
            path.line(to: CGPoint(x: base.x + x * head * 0.12, y: base.y + y * head * 0.12))
        case .pen:
            if points.count == 1 || (points.count == 2 && first == end) {
                NSBezierPath(ovalIn: CGRect(x: first.x - width / 2, y: first.y - width / 2,
                                            width: width, height: width)).fill()
                return
            }
            path = NSBezierPath()
            path.move(to: first)
            for point in points.dropFirst() { path.line(to: point) }
        case .text:
            let string = text as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: width, weight: .semibold), .foregroundColor: color
            ]
            let size = string.size(withAttributes: attributes)
            let x = max(0, min(first.x, bounds.width - size.width))
            let lineWidth = min(bounds.width, size.width.rounded(.up) + 2)
            let space = CGSize(width: lineWidth, height: .greatestFiniteMagnitude)
            let height = string.boundingRect(with: space, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                              attributes: attributes).height.rounded(.up) + 2
            let y = max(0, min(first.y, bounds.height - height))
            string.draw(with: CGRect(x: x, y: y, width: lineWidth, height: height),
                        options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes)
            return
        }
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }

    private func bitmap(_ size: CGSize, source: CGImage) throws -> CGContext {
        let space = source.colorSpace?.model == .rgb ? source.colorSpace : nil
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: 0, space: space ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ShotError.invalidImage }
        return context
    }

    func rendered(on source: CGImage) throws -> CGImage {
        guard useful else { return source }
        let area = rect.integral.intersection(source.pixels)
        if tool == .crop {
            guard !area.isEmpty, let result = source.cropping(to: area) else { throw ShotError.invalidImage }
            return result
        }
        let context = try bitmap(source.pixels.size, source: source)
        context.draw(source, in: source.pixels)
        if tool == .mosaic && solid {
            guard !area.isEmpty else { throw ShotError.invalidImage }
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: area.minX, y: source.pixels.height - area.maxY,
                                width: area.width, height: area.height))
        } else if tool == .mosaic {
            guard !area.isEmpty, let patch = source.cropping(to: area) else { throw ShotError.invalidImage }
            let smallSize = CGSize(width: max(1, ceil(area.width / width)), height: max(1, ceil(area.height / width)))
            let small = try bitmap(smallSize, source: source)
            small.interpolationQuality = .high
            small.draw(patch, in: CGRect(origin: .zero, size: smallSize))
            guard let blocks = small.makeImage() else { throw ShotError.invalidImage }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(blocks, in: CGRect(x: area.minX, y: source.pixels.height - area.maxY,
                                            width: area.width, height: area.height))
        } else {
            context.translateBy(x: 0, y: source.pixels.height)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            draw(in: source.pixels)
            NSGraphicsContext.restoreGraphicsState()
        }
        guard let result = context.makeImage() else { throw ShotError.invalidImage }
        return result
    }
}

/// History stores lightweight drawing commands, not a full Retina bitmap for each stroke.
final class EditorModel: ObservableObject {
    let source: Shot
    @Published private(set) var bitmap: CGImage
    @Published var tool = EditTool.box
    @Published var tone = 0
    @Published var thickness = 1
    @Published var font = 1
    @Published var block = 1
    @Published var draft: Mark?
    @Published var input = ""
    @Published var textAnchor: CGPoint?
    @Published var scale: CGFloat = 1
    @Published var zoom: CGFloat = 1
    @Published var error: String?
    @Published private(set) var cursor = 0
    private var actions: [Mark?] = [] // nil denotes a reversible return to the original.
    var canUndo: Bool { cursor > 0 || draft != nil || textAnchor != nil || !input.isEmpty }
    var canRedo: Bool { cursor < actions.count }
    var hasChanges: Bool { (cursor > 0 && actions[cursor - 1] != nil) || draft != nil || !input.isEmpty }
    var textMark: Mark? {
        guard let anchor = textAnchor else { return nil }
        let mark = make(tool: .text, point: anchor)
        return mark.useful ? mark : nil
    }
    var crop: Mark? { draft?.tool == .crop ? draft : nil }

    init(_ source: Shot) {
        self.source = source
        self.bitmap = source.bitmap
    }

    func make(tool: EditTool, point: CGPoint) -> Mark {
        let width: CGFloat
        switch tool {
        case .text: width = [16, 23, 34][font]
        case .mosaic: width = [7, 13, 22, 1][block]
        default: width = [2, 4, 7][thickness]
        }
        return Mark(tool: tool, points: [point], color: Ink.palette[tone].color,
                    width: max(1, width / max(scale, 0.001)), text: tool == .text ? input : "",
                    solid: tool == .mosaic && block == 3)
    }

    @discardableResult
    func perform(_ operation: Mark?) -> Bool {
        if let operation, !operation.useful { return false }
        do {
            let image = try operation?.rendered(on: bitmap) ?? source.bitmap
            actions.removeSubrange(cursor...)
            actions.append(operation)
            cursor += 1
            error = nil
            clearDraft()
            bitmap = image
            if operation == nil || operation?.tool == .crop { zoom = 1 }
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func clearDraft() {
        draft = nil
        input = ""
        textAnchor = nil
    }

    @discardableResult
    func commit() -> Bool {
        if let mark = textMark { return perform(mark) }
        if !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && textAnchor == nil {
            error = "请先点按图片，选择文字放置位置。"
            return false
        }
        if let mark = draft, mark.useful { return perform(mark) }
        clearDraft()
        return true
    }

    func select(_ newTool: EditTool) {
        guard newTool != tool else { return }
        if tool == .text && !commit() { return }
        clearDraft()
        error = nil
        tool = newTool
    }

    func undo() {
        if draft != nil || textAnchor != nil || !input.isEmpty {
            clearDraft()
            error = nil
            return
        }
        guard cursor > 0 else { return }
        do {
            var image = source.bitmap
            let steps = actions.prefix(cursor - 1)
            let start = steps.lastIndex(where: { $0 == nil }).map { $0 + 1 } ?? 0
            for mark in steps.dropFirst(start).compactMap({ $0 }) {
                image = try autoreleasepool { try mark.rendered(on: image) }
            }
            bitmap = image
            cursor -= 1
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func redo() {
        guard canRedo else { return }
        do {
            clearDraft()
            bitmap = try actions[cursor]?.rendered(on: bitmap) ?? source.bitmap
            cursor += 1
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func finish() throws -> Shot? {
        guard commit() else { return nil }
        if cursor == 0 || actions[cursor - 1] == nil { return source }
        return try Shot(data: bitmap.png())
    }
}
