import SwiftUI
import AppKit

extension Tests {
    /// Sample one top-left origin pixel in a known RGBA color space.
    static func rgba(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: 4))
    }

    static func testEditor(_ sample: Shot, board: NSPasteboard, build: URL) throws {
        let img = sample.bitmap
        let state = EditorModel(sample)
        check(state.tool == .box, "new editor starts with the rectangle annotation tool")
        try check(state.finish()?.data == sample.data, "no edits preserve exact source PNG")
        let surface = DrawingSurface(model: state, startText: {})
        surface.frame = CGRect(x: 0, y: 0, width: CGFloat(img.width) / 2, height: CGFloat(img.height) / 2)
        check(surface.pixel(at: CGPoint(x: 42, y: 60)) == CGPoint(x: 84, y: 120), "Retina canvas maps to full pixels")
        check(surface.pixel(at: CGPoint(x: -12, y: 9000)) == CGPoint(x: 0, y: img.height), "drag outside image stays within bounds")
        let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let start = CGPoint(x: 30, y: 30), end = CGPoint(x: 180, y: 125)
        let line = Mark(tool: .pen, points: [start, CGPoint(x: 155, y: 30)], color: red, width: 10)
        check(state.perform(line), "draw pen stroke")
        let paintedRed = rgba(state.bitmap, 70, 30)
        // Conversion through a display ICC profile can round-trip an sRGB channel by several levels.
        check(paintedRed[0] >= 235 && paintedRed[1] <= 20 && paintedRed[2] <= 20 && paintedRed[3] == 255,
              "pen in top-left orientation, sRGB \(paintedRed)")
        check(rgba(state.bitmap, 70, img.height - 30) == rgba(img, 70, img.height - 30), "opposite edge untouched")
        let crop = Mark(tool: .crop, points: [end, CGPoint(x: 20, y: 15)], color: red, width: 2)
        _ = state.perform(crop)
        check(state.bitmap.width == 160 && state.bitmap.height == 110, "reverse drag crops exact dimensions")
        check(rgba(state.bitmap, 50, 15) == paintedRed, "crop includes intended original stroke")
        state.undo()
        check(state.bitmap.width == img.width && state.canRedo, "undo crop restores full size")
        state.redo()
        check(state.bitmap.width == 160 && state.canUndo, "redo crop")
        _ = state.perform(nil)
        try check(state.finish()?.data == sample.data, "restore original does not recompress")
        state.undo()
        check(state.bitmap.width == 160, "undo restore")
        _ = state.perform(Mark(tool: .mosaic, points: [CGPoint(x: 48,y: 1), CGPoint(x: 78,y: 31)],
                               color: red, width: 40))
        check(!state.canRedo, "new annotation clears redo history")
        check(rgba(state.bitmap, 58, 5) == rgba(state.bitmap, 58, 15) &&
              rgba(state.bitmap, 59, 15) != paintedRed, "mosaic flattens selected pixels")
        check(rgba(state.bitmap, 30, 15) == paintedRed, "mosaic leaves adjacent pixels intact")
        state.block = 3
        var blackout = state.make(tool: .mosaic, point: CGPoint(x: 18, y: 7))
        blackout.points.append(CGPoint(x: 43, y: 24))
        check(state.perform(blackout) && rgba(state.bitmap, 30, 15) == [0,0,0,255], "solid blackout replaces every covered pixel")
        let edited = try state.finish()!
        check(rgba(edited.bitmap, 30, 15) == [0,0,0,255], "solid blackout is flattened in saved PNG")
        check(edited.width == 160 && edited.height == 110, "edited PNG has native cropped dimensions")
        let tempFolder = build.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempFolder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: tempFolder) }
        let originalFile = try sample.save(in: tempFolder)
        let newFile = try edited.save(in: tempFolder)
        try check(originalFile != newFile && Data(contentsOf: originalFile) == sample.data &&
                  Data(contentsOf: newFile) == edited.data, "save edits as a new PNG, never overwrite original")
        try edited.copy(to: board)
        check(board.data(forType: .png) == edited.data && NSImage(pasteboard: board) != nil, "paste edited PNG via private board")
        board.clearContents()

        let example = EditorModel(sample)
        let w = CGFloat(img.width), h = CGFloat(img.height)
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x*w, y: y*h) }
        let border = Mark(tool: .box, points: [pt(0.057,0.20), pt(0.49,0.34)], color: red, width: 5)
        let arrow = Mark(tool: .arrow, points: [pt(0.46,0.11),pt(0.34,0.196)], color: red, width: 5)
        let oval = Mark(tool: .oval, points: [pt(0.808,0.44),pt(0.94,0.555)], color: Ink.palette[4].color, width: 5)
        for mark in [border, arrow, oval] {
            let before = try example.bitmap.png()
            check(example.perform(mark), "commit " + mark.tool.rawValue)
            try check(example.bitmap.png() != before, "visible pixels for " + mark.tool.rawValue)
        }
        example.tool = .text
        example.input = "框选"
        check(!example.commit() && example.error != nil, "unplaced text cannot be silently lost on export")
        example.textAnchor = pt(0.47,0.066)
        example.scale = 420 / w
        let beforeText = try example.bitmap.png()
        check(example.commit(), "Chinese text placement")
        try check(example.bitmap.png() != beforeText, "text is embedded into the output PNG")
        let marked = try example.finish()!
        check(marked.width == sample.width && marked.height == sample.height, "markup preserves full screenshot dimensions")
        try marked.data.write(to: build.appendingPathComponent("marked.png"))
        example.tool = .box
        let view = ShotEditorView(model: example, delivery: .both, output: { _ in }, cancel: {})
        _ = try render(view.frame(width: 1000, height: 690), name: "editor", dark: false, build: build)
        example.tool = .crop
        example.draft = Mark(tool: .crop, points: [pt(0.03,0.1),pt(0.94,0.68)], color: red, width: 5)
        _ = try render(view.frame(width: 816, height: 572), name: "editor-crop", dark: true, build: build)
        try check(example.finish()!.width == Int(CGFloat(w*0.94).rounded(.up) - CGFloat(w*0.03).rounded(.down)),
                  "export includes pending crop")
        check(sample.data == (try? Data(contentsOf: build.appendingPathComponent("settings.png"))), "editor never mutates captured PNG")
    }
}
