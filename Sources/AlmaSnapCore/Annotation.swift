import Foundation
import CoreGraphics
import CoreText
import AppKit

public struct RGBA: Equatable, Hashable {
    public var r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat
    public init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
    public init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        if s.count == 6 {
            r = CGFloat((v >> 16) & 0xFF) / 255
            g = CGFloat((v >> 8) & 0xFF) / 255
            b = CGFloat(v & 0xFF) / 255
            a = 1
        } else if s.count == 8 {
            r = CGFloat((v >> 24) & 0xFF) / 255
            g = CGFloat((v >> 16) & 0xFF) / 255
            b = CGFloat((v >> 8) & 0xFF) / 255
            a = CGFloat(v & 0xFF) / 255
        } else {
            r = 1; g = 0; b = 0; a = 1
        }
    }
    public var hexString: String {
        String(format: "#%02X%02X%02X",
               Int((min(max(r, 0), 1) * 255).rounded()),
               Int((min(max(g, 0), 1) * 255).rounded()),
               Int((min(max(b, 0), 1) * 255).rounded()))
    }
    public var cgColor: CGColor {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGColor(colorSpace: cs, components: [r, g, b, a].map { min(max($0, 0), 1) })!
    }
    public var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }

    /// Relative luminance (ITU-R BT.709) in [0, 1].
    public var relativeLuminance: CGFloat {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// High-contrast foreground color (dark ink on light fills like white/yellow, white on darker fills).
    public var contrastingForeground: RGBA {
        relativeLuminance > 0.65 ? RGBA(r: 0.1, g: 0.1, b: 0.12) : .white
    }

    public static let red = RGBA(r: 250.0 / 255.0, g: 81.0 / 255.0, b: 81.0 / 255.0) // #FA5151
    public static let yellow = RGBA(r: 1.0, g: 0.84, b: 0.0)
    public static let blue = RGBA(r: 0.0, g: 0.48, b: 1.0)
    public static let green = RGBA(r: 0.19, g: 0.75, b: 0.35)
    public static let white = RGBA(r: 1, g: 1, b: 1)
    public static let black = RGBA(r: 0, g: 0, b: 0)
    public static let palette: [RGBA] = [.red, .yellow, .blue, .green, .white, .black]
}

/// All coordinates are in the selection image's pixel space, origin top-left, y down.
public enum Annotation: Equatable {
    case rect(CGRect, color: RGBA, lineWidth: CGFloat)
    case ellipse(CGRect, color: RGBA, lineWidth: CGFloat)
    case arrow(from: CGPoint, to: CGPoint, color: RGBA, lineWidth: CGFloat)
    case pen(points: [CGPoint], color: RGBA, lineWidth: CGFloat)
    case mosaic(rect: CGRect, blockSize: CGFloat)
    case text(string: String, origin: CGPoint, color: RGBA, fontSize: CGFloat)
    case step(number: Int, center: CGPoint, color: RGBA, diameter: CGFloat)

    /// Shift annotation coordinates by `delta` pixels (used when the selection origin moves/resizes).
    public func translated(by delta: CGPoint) -> Annotation {
        if delta.x == 0 && delta.y == 0 { return self }
        switch self {
        case .rect(let r, let color, let lw):
            return .rect(r.offsetBy(dx: delta.x, dy: delta.y), color: color, lineWidth: lw)
        case .ellipse(let r, let color, let lw):
            return .ellipse(r.offsetBy(dx: delta.x, dy: delta.y), color: color, lineWidth: lw)
        case .arrow(let from, let to, let color, let lw):
            return .arrow(
                from: CGPoint(x: from.x + delta.x, y: from.y + delta.y),
                to: CGPoint(x: to.x + delta.x, y: to.y + delta.y),
                color: color,
                lineWidth: lw
            )
        case .pen(let points, let color, let lw):
            return .pen(
                points: points.map { CGPoint(x: $0.x + delta.x, y: $0.y + delta.y) },
                color: color,
                lineWidth: lw
            )
        case .mosaic(let rect, let blockSize):
            return .mosaic(rect: rect.offsetBy(dx: delta.x, dy: delta.y), blockSize: blockSize)
        case .text(let string, let origin, let color, let fontSize):
            return .text(
                string: string,
                origin: CGPoint(x: origin.x + delta.x, y: origin.y + delta.y),
                color: color,
                fontSize: fontSize
            )
        case .step(let number, let center, let color, let diameter):
            return .step(
                number: number,
                center: CGPoint(x: center.x + delta.x, y: center.y + delta.y),
                color: color,
                diameter: diameter
            )
        }
    }

    public var isMosaic: Bool {
        if case .mosaic = self { return true }
        return false
    }

    /// Whether this annotation supports interactive selection, dragging, or editing.
    public var isEditable: Bool {
        switch self {
        case .rect, .ellipse, .arrow, .pen, .text, .step, .mosaic:
            return true
        }
    }

    /// Bounding rect in selection pixel coordinates used to clamp drag translation inside the canvas.
    public var translationBounds: CGRect {
        switch self {
        case .rect(let r, _, _), .ellipse(let r, _, _), .mosaic(let r, _):
            return r.standardized
        case .arrow(let from, let to, _, _):
            return CGRect(
                x: min(from.x, to.x),
                y: min(from.y, to.y),
                width: abs(to.x - from.x),
                height: abs(to.y - from.y)
            )
        case .pen(let points, _, _):
            guard let first = points.first else { return .zero }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points.dropFirst() {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        case .text(let string, let origin, _, let fontSize):
            return AnnotationRenderer.textBoundingRect(string: string, origin: origin, fontSize: fontSize)
        case .step(_, let center, _, let diameter):
            return AnnotationRenderer.stepBoundingRect(center: center, diameter: diameter)
        }
    }
}

public struct AnnotationDocument: Equatable {
    public private(set) var items: [Annotation] = []
    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []

    public init() {}
    public init(items: [Annotation]) { self.items = items }

    public mutating func add(_ a: Annotation) {
        undoStack.append(items)
        items.append(a)
        redoStack.removeAll()
    }

    @discardableResult
    public mutating func update(at index: Int, with a: Annotation) -> Bool {
        guard items.indices.contains(index), items[index] != a else { return false }
        undoStack.append(items)
        items[index] = a
        redoStack.removeAll()
        return true
    }

    @discardableResult
    public mutating func remove(at index: Int) -> Bool {
        guard items.indices.contains(index) else { return false }
        undoStack.append(items)
        let removed = items.remove(at: index)
        if case .step = removed {
            renumberSteps()
        }
        redoStack.removeAll()
        return true
    }

    /// The next sequential step badge number (1-based) given the current items.
    public var nextStepNumber: Int {
        items.reduce(into: 0) { count, item in
            if case .step = item { count += 1 }
        } + 1
    }

    private mutating func renumberSteps() {
        var next = 1
        for i in items.indices {
            if case let .step(_, center, color, diameter) = items[i] {
                items[i] = .step(number: next, center: center, color: color, diameter: diameter)
                next += 1
            }
        }
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let prev = undoStack.popLast() else { return false }
        redoStack.append(items)
        items = prev
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(items)
        items = next
        return true
    }

    public mutating func translateAll(by delta: CGPoint) {
        guard delta.x != 0 || delta.y != 0 else { return }
        items = items.map { $0.translated(by: delta) }
        undoStack = undoStack.map { $0.map { $0.translated(by: delta) } }
        redoStack = redoStack.map { $0.map { $0.translated(by: delta) } }
    }

    public mutating func removeAll() {
        items.removeAll()
        undoStack.removeAll()
        redoStack.removeAll()
    }
}

public enum AnnotationRenderer {
    private struct TextSizeCacheKey: Hashable {
        let string: String
        let fontSizeBits: UInt64
    }

    private static let textSizeCacheLock = NSLock()
    private static var textSizeCache: [TextSizeCacheKey: CGSize] = [:]
    private static let maxTextSizeCacheEntries = 256

    /// Crop a CGImage to a pixel rect (top-left origin) and materialize it into a standalone bitmap
    /// so downstream consumers (PinWindow, OCRResultWindow) never retain the full-screen IOSurface/CGImage.
    public static func crop(_ image: CGImage, to rect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let r = rect.integral.intersection(bounds)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
        guard let sub = image.cropping(to: r) else { return nil }
        return materialize(sub)
    }

    /// Copy a CGImage into a fresh, tightly-sized bitmap preserving its RGB color space (e.g. Display P3).
    public static func materialize(_ image: CGImage) -> CGImage {
        let w = image.width, h = image.height
        guard w > 0, h > 0,
              let ctx = makeBitmapContext(width: w, height: h, matching: image) else {
            return image
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    private static func makeBitmapContext(width: Int, height: Int, matching image: CGImage) -> CGContext? {
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        if let cs = image.colorSpace, cs.model == .rgb,
           let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                               space: cs, bitmapInfo: bitmapInfo) {
            return ctx
        }
        let fallback = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: fallback, bitmapInfo: bitmapInfo)
    }

    /// Render annotations onto the base image (all coords in base image pixels, top-left origin).
    /// Preserves the base image's RGB color space (e.g. Display P3) to avoid color shift.
    public static func render(base: CGImage, annotations: [Annotation]) -> CGImage {
        if annotations.isEmpty { return base }
        let w = base.width, h = base.height
        guard w > 0, h > 0 else { return base }
        guard let ctx = makeBitmapContext(width: w, height: h, matching: base) else { return base }

        // CGContext is bottom-left origin by default: drawing base without transform keeps it upright.
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: w, height: h))

        // Annotations use top-left origin pixel coordinates: flip locally while drawing them.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        draw(annotations, in: ctx, canvasSize: CGSize(width: w, height: h), source: base)
        ctx.restoreGState()
        return ctx.makeImage() ?? base
    }

    /// Draw annotations into an already top-left-origin (flipped) context in pixel coordinates.
    public static func draw(
        _ annotations: [Annotation],
        in ctx: CGContext,
        canvasSize: CGSize? = nil,
        source: CGImage? = nil,
        preferSourceForMosaic: Bool = false
    ) {
        let fallbackSize = source.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
        let size = canvasSize ?? fallbackSize
        // Mosaic stays under strokes and shapes so later redaction does not hide lines, boxes, or ellipses.
        let ordered = annotations.filter(\.isMosaic) + annotations.filter { !$0.isMosaic }

        for a in ordered {
            switch a {
            case .rect(let r, let color, let lw):
                if r.width <= lw || r.height <= lw {
                    ctx.setFillColor(color.cgColor)
                    ctx.fill(r)
                } else {
                    ctx.setStrokeColor(color.cgColor)
                    ctx.setLineWidth(lw)
                    ctx.setLineJoin(.round)
                    ctx.stroke(r.insetBy(dx: lw / 2, dy: lw / 2))
                }

            case .ellipse(let r, let color, let lw):
                if r.width <= lw || r.height <= lw {
                    ctx.setFillColor(color.cgColor)
                    ctx.fillEllipse(in: r)
                } else {
                    ctx.setStrokeColor(color.cgColor)
                    ctx.setLineWidth(lw)
                    ctx.strokeEllipse(in: r.insetBy(dx: lw / 2, dy: lw / 2))
                }

            case .arrow(let from, let to, let color, let lw):
                let poly = arrowPolygon(from: from, to: to, lineWidth: lw)
                guard poly.count >= 3 else { continue }
                ctx.setFillColor(color.cgColor)
                ctx.move(to: poly[0])
                for p in poly.dropFirst() { ctx.addLine(to: p) }
                ctx.closePath()
                ctx.fillPath()

            case .pen(let points, let color, let lw):
                guard points.count > 1 else { continue }
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(lw)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.move(to: points[0])
                if points.count == 2 {
                    ctx.addLine(to: points[1])
                } else {
                    for i in 1..<(points.count - 1) {
                        let mid = CGPoint(x: (points[i].x + points[i + 1].x) * 0.5,
                                          y: (points[i].y + points[i + 1].y) * 0.5)
                        ctx.addQuadCurve(to: mid, control: points[i])
                    }
                    ctx.addLine(to: points[points.count - 1])
                }
                ctx.strokePath()

            case .mosaic(let rect, let blockSize):
                // Sample from the current composited canvas (or pre-composited source for live onscreen preview)
                // cropping ONLY the target rect.
                let snapshot = preferSourceForMosaic ? (source ?? ctx.makeImage()) : (ctx.makeImage() ?? source)
                applyMosaic(ctx: ctx, snapshot: snapshot, canvasSize: size, rect: rect, blockSize: max(4, blockSize))

            case .text(let string, let origin, let color, let fontSize):
                drawText(ctx: ctx, string: string, origin: origin, color: color, fontSize: fontSize)

            case .step(let number, let center, let color, let diameter):
                drawStep(ctx: ctx, number: number, center: center, color: color, diameter: diameter)
            }
        }
    }

    /// Sub-region box-averaged pixelation: only allocates pixels for `rect`, averages blocks in-place
    /// inside a single PixelBuffer, and emits ONE CGImage draw call instead of thousands of ctx.fill calls.
    private static func applyMosaic(ctx: CGContext, snapshot: CGImage?, canvasSize: CGSize, rect: CGRect, blockSize: CGFloat) {
        guard let snapshot, snapshot.width > 0, snapshot.height > 0 else { return }
        let bounds = CGRect(x: 0, y: 0, width: snapshot.width, height: snapshot.height)
        let r = rect.integral.intersection(bounds)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return }
        guard let subImage = snapshot.cropping(to: r) else { return }
        guard var px = PixelBuffer(image: subImage) else { return }

        let bs = max(4, Int(blockSize.rounded()))
        let rw = px.width
        let rh = px.height
        let rowStride = rw * 4

        px.data.withUnsafeMutableBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            var by = 0
            while by < rh {
                let bh = min(bs, rh - by)
                var bx = 0
                while bx < rw {
                    let bw = min(bs, rw - bx)
                    var sumR = 0, sumG = 0, sumB = 0, sumA = 0
                    let count = bw * bh
                    for py in by..<(by + bh) {
                        var off = py * rowStride + bx * 4
                        let end = off + bw * 4
                        while off < end {
                            sumR += Int(base[off])
                            sumG += Int(base[off + 1])
                            sumB += Int(base[off + 2])
                            sumA += Int(base[off + 3])
                            off += 4
                        }
                    }
                    let avgR = UInt8((sumR + count / 2) / count)
                    let avgG = UInt8((sumG + count / 2) / count)
                    let avgB = UInt8((sumB + count / 2) / count)
                    let avgA = UInt8((sumA + count / 2) / count)
                    for py in by..<(by + bh) {
                        var off = py * rowStride + bx * 4
                        let end = off + bw * 4
                        while off < end {
                            base[off] = avgR
                            base[off + 1] = avgG
                            base[off + 2] = avgB
                            base[off + 3] = avgA
                            off += 4
                        }
                    }
                    bx += bs
                }
                by += bs
            }
        }

        guard let mosaicImg = px.makeCGImage(matching: subImage) else { return }
        // `ctx` is flipped (top-left origin): flip locally so `mosaicImg` draws upright into `r`.
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .none
        ctx.draw(mosaicImg, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    private static func drawText(ctx: CGContext, string: String, origin: CGPoint, color: RGBA, fontSize: CGFloat) {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let ascent = font.ascender
        let lineHeight = max(fontSize * 1.2, ceil(font.ascender - font.descender + font.leading))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color.cgColor
        ]
        let lines = string.components(separatedBy: "\n")
        for (idx, textLine) in lines.enumerated() {
            if textLine.isEmpty { continue }
            let attr = NSAttributedString(string: textLine, attributes: attrs)
            let ctLine = CTLineCreateWithAttributedString(attr)
            let baselineY = origin.y + ascent + CGFloat(idx) * lineHeight
            ctx.saveGState()
            ctx.translateBy(x: origin.x, y: baselineY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.textPosition = .zero
            CTLineDraw(ctLine, ctx)
            ctx.restoreGState()
        }
    }

    /// Map toolbar line width (in image pixels) and display scale to a step badge diameter in pixels.
    public static func stepDiameter(forLineWidthPixels lineWidth: CGFloat, scale: CGFloat) -> CGFloat {
        let s = max(0.5, scale)
        let lwPt = lineWidth / s
        let diameterPt: CGFloat
        if lwPt <= 2.5 {
            diameterPt = 18
        } else if lwPt <= 4.5 {
            diameterPt = 24
        } else {
            diameterPt = 30
        }
        return diameterPt * s
    }

    /// Clamp a step badge center so the full badge stays inside `bounds` (handles oversized badges gracefully).
    public static func clampedStepCenter(_ rawCenter: CGPoint, diameter: CGFloat, in bounds: CGRect) -> CGPoint {
        let r = max(2, diameter * 0.5)
        let minX = bounds.minX + r
        let maxX = bounds.maxX - r
        let minY = bounds.minY + r
        let maxY = bounds.maxY - r
        let x: CGFloat = minX <= maxX ? min(max(rawCenter.x, minX), maxX) : bounds.midX
        let y: CGFloat = minY <= maxY ? min(max(rawCenter.y, minY), maxY) : bounds.midY
        return CGPoint(x: x, y: y)
    }

    private static func drawStep(ctx: CGContext, number: Int, center: CGPoint, color: RGBA, diameter: CGFloat) {
        let d = max(10, diameter)
        let r = d * 0.5
        let borderWidth = max(1.2, d * 0.055)
        let circleRect = CGRect(x: center.x - r, y: center.y - r, width: d, height: d)
        let insetRect = circleRect.insetBy(dx: borderWidth * 0.5, dy: borderWidth * 0.5)

        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: insetRect)

        // Subtle high-contrast outline so the badge stays legible over matching backgrounds.
        let ringColor = color.relativeLuminance > 0.65
            ? RGBA(r: 0, g: 0, b: 0, a: 0.32).cgColor
            : RGBA(r: 1, g: 1, b: 1, a: 0.9).cgColor
        ctx.setStrokeColor(ringColor)
        ctx.setLineWidth(borderWidth)
        ctx.strokeEllipse(in: insetRect)

        let label = "\(number)"
        let fontRatio: CGFloat
        switch label.count {
        case 1: fontRatio = 0.56
        case 2: fontRatio = 0.45
        default: fontRatio = 0.35
        }
        let font = NSFont.systemFont(ofSize: max(8, d * fontRatio), weight: .bold)
        let fg = color.contrastingForeground
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: fg.cgColor
        ]
        let attr = NSAttributedString(string: label, attributes: attrs)
        let ctLine = CTLineCreateWithAttributedString(attr)
        var glyphBounds = CTLineGetBoundsWithOptions(ctLine, [.useGlyphPathBounds])
        if glyphBounds.isEmpty {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, nil))
            glyphBounds = CGRect(x: 0, y: -descent, width: width, height: ascent + descent)
        }

        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = CGPoint(
            x: -(glyphBounds.minX + glyphBounds.width * 0.5),
            y: -(glyphBounds.minY + glyphBounds.height * 0.5)
        )
        CTLineDraw(ctLine, ctx)
        ctx.restoreGState()
    }

    /// Compute the 6-vertex tapered arrow polygon (from tail to tip):
    /// `[from, neckLeft, barbLeft, to, barbRight, neckRight]`.
    /// Returns an empty array when `hypot(to - from) <= 0.5`.
    public static func arrowPolygon(from: CGPoint, to: CGPoint, lineWidth lw: CGFloat) -> [CGPoint] {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let dist = hypot(dx, dy)
        guard dist > 0.5 else { return [] }

        let ux = dx / dist
        let uy = dy / dist
        let nx = -uy
        let ny = ux

        // Tapered needle tail widening linearly into a solid shaft neck,
        // with slightly swept-back triangular arrowhead barbs.
        let clampedLW = max(1, lw)
        let maxHeadLen = clampedLW * 6.2
        let minHeadLen = clampedLW * 4.6
        let idealHeadLen = min(maxHeadLen, max(minHeadLen, dist * 0.15))
        let headLen = min(idealHeadLen, dist * 0.52)

        let neckBack = headLen * 0.88
        let headHalfW = headLen * 0.41
        let neckHalfW = headHalfW * 0.37

        let neckCenter = CGPoint(x: to.x - ux * neckBack, y: to.y - uy * neckBack)
        let barbBase = CGPoint(x: to.x - ux * headLen, y: to.y - uy * headLen)

        let neckLeft = CGPoint(x: neckCenter.x + nx * neckHalfW, y: neckCenter.y + ny * neckHalfW)
        let barbLeft = CGPoint(x: barbBase.x + nx * headHalfW, y: barbBase.y + ny * headHalfW)
        let barbRight = CGPoint(x: barbBase.x - nx * headHalfW, y: barbBase.y - ny * headHalfW)
        let neckRight = CGPoint(x: neckCenter.x - nx * neckHalfW, y: neckCenter.y - ny * neckHalfW)

        return [from, neckLeft, barbLeft, to, barbRight, neckRight]
    }

    /// Compute the bounding rect (in selection pixel coordinates) of a text annotation.
    public static func textBoundingRect(string: String, origin: CGPoint, fontSize: CGFloat) -> CGRect {
        let key = TextSizeCacheKey(string: string, fontSizeBits: Double(fontSize).bitPattern)
        textSizeCacheLock.lock()
        if let cached = textSizeCache[key] {
            textSizeCacheLock.unlock()
            return CGRect(origin: origin, size: cached)
        }
        textSizeCacheLock.unlock()

        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let lineHeight = max(fontSize * 1.2, ceil(font.ascender - font.descender + font.leading))
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let lines = string.components(separatedBy: "\n")
        var maxWidth: CGFloat = 0
        for textLine in lines {
            if textLine.isEmpty { continue }
            let attr = NSAttributedString(string: textLine, attributes: attrs)
            let ctLine = CTLineCreateWithAttributedString(attr)
            let typographicWidth = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
            maxWidth = max(maxWidth, ceil(typographicWidth))
        }
        let size = CGSize(
            width: max(fontSize * 0.8, maxWidth),
            height: max(lineHeight, CGFloat(max(1, lines.count)) * lineHeight)
        )

        textSizeCacheLock.lock()
        if textSizeCache.count >= maxTextSizeCacheEntries {
            textSizeCache.removeAll(keepingCapacity: true)
        }
        textSizeCache[key] = size
        textSizeCacheLock.unlock()

        return CGRect(origin: origin, size: size)
    }

    /// Compute the bounding rect (in selection pixel coordinates) of a pen stroke.
    public static func penBoundingRect(points: [CGPoint], lineWidth: CGFloat) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        let pad = max(0, lineWidth * 0.5)
        return CGRect(x: minX - pad, y: minY - pad, width: (maxX - minX) + pad * 2, height: (maxY - minY) + pad * 2)
    }

    /// Hit-test a point (in selection pixel coordinates) against a tapered arrow.
    public static func hitTestArrow(point: CGPoint, from: CGPoint, to: CGPoint, lineWidth: CGFloat, tolerance: CGFloat = 10) -> Bool {
        let poly = arrowPolygon(from: from, to: to, lineWidth: lineWidth)
        guard poly.count >= 3 else { return false }
        if pointInPolygon(point, polygon: poly) { return true }
        return distanceToSegment(point: point, a: from, b: to) <= max(tolerance, lineWidth * 0.6)
    }

    /// Hit-test a point against a rectangle annotation's stroke (or whole area if very small).
    public static func hitTestRect(point: CGPoint, rect: CGRect, lineWidth: CGFloat, tolerance: CGFloat = 10) -> Bool {
        let r = rect.standardized
        guard r.width >= 1, r.height >= 1 else { return false }
        let tol = max(tolerance, lineWidth * 0.5 + tolerance * 0.5)
        let outer = r.insetBy(dx: -tol, dy: -tol)
        guard outer.contains(point) else { return false }
        if r.width <= tol * 2 || r.height <= tol * 2 {
            return true
        }
        let tl = CGPoint(x: r.minX, y: r.minY)
        let tr = CGPoint(x: r.maxX, y: r.minY)
        let br = CGPoint(x: r.maxX, y: r.maxY)
        let bl = CGPoint(x: r.minX, y: r.maxY)
        return distanceToSegment(point: point, a: tl, b: tr) <= tol
            || distanceToSegment(point: point, a: tr, b: br) <= tol
            || distanceToSegment(point: point, a: br, b: bl) <= tol
            || distanceToSegment(point: point, a: bl, b: tl) <= tol
    }

    /// Hit-test a point against an ellipse annotation's stroke (or whole area if very small).
    public static func hitTestEllipse(point: CGPoint, rect: CGRect, lineWidth: CGFloat, tolerance: CGFloat = 10) -> Bool {
        let r = rect.standardized
        guard r.width >= 1, r.height >= 1 else { return false }
        let tol = max(tolerance, lineWidth * 0.5 + tolerance * 0.5)
        guard r.insetBy(dx: -tol, dy: -tol).contains(point) else { return false }
        let cx = r.midX
        let cy = r.midY
        let dx = point.x - cx
        let dy = point.y - cy
        let strokeRect = (r.width > lineWidth && r.height > lineWidth) ? r.insetBy(dx: lineWidth / 2, dy: lineWidth / 2) : r
        let rx = max(1, strokeRect.width / 2)
        let ry = max(1, strokeRect.height / 2)

        let outerRx = rx + tol
        let outerRy = ry + tol
        let outerNorm = (dx * dx) / (outerRx * outerRx) + (dy * dy) / (outerRy * outerRy)
        guard outerNorm <= 1.0 else { return false }

        if rx <= tol || ry <= tol {
            return true
        }
        let innerRx = rx - tol
        let innerRy = ry - tol
        let innerNorm = (dx * dx) / (innerRx * innerRx) + (dy * dy) / (innerRy * innerRy)
        return innerNorm >= 1.0
    }

    /// Hit-test a point against a freehand pen stroke.
    public static func hitTestPen(point: CGPoint, points: [CGPoint], lineWidth: CGFloat, tolerance: CGFloat = 10) -> Bool {
        guard points.count >= 2 else { return false }
        let tol = max(tolerance, lineWidth * 0.5 + tolerance * 0.5)
        let bbox = penBoundingRect(points: points, lineWidth: lineWidth)
        guard bbox.insetBy(dx: -tol, dy: -tol).contains(point) else { return false }
        for i in 0..<(points.count - 1) {
            if distanceToSegment(point: point, a: points[i], b: points[i + 1]) <= tol {
                return true
            }
        }
        return false
    }

    /// Compute the bounding rect (in selection pixel coordinates) of a step badge.
    public static func stepBoundingRect(center: CGPoint, diameter: CGFloat) -> CGRect {
        let d = max(4, diameter)
        let r = d * 0.5
        return CGRect(x: center.x - r, y: center.y - r, width: d, height: d)
    }

    /// Hit-test a point against a text annotation's bounding box.
    public static func hitTestText(point: CGPoint, string: String, origin: CGPoint, fontSize: CGFloat, tolerance: CGFloat = 8) -> Bool {
        let bbox = textBoundingRect(string: string, origin: origin, fontSize: fontSize)
        return bbox.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
    }

    /// Hit-test a point against a circular step badge.
    public static func hitTestStep(point: CGPoint, center: CGPoint, diameter: CGFloat, tolerance: CGFloat = 6) -> Bool {
        let r = max(2, diameter * 0.5) + max(0, tolerance)
        return hypot(point.x - center.x, point.y - center.y) <= r
    }

    /// Hit-test a point against a mosaic rectangle (the whole filled region is selectable).
    public static func hitTestMosaic(point: CGPoint, rect: CGRect, tolerance: CGFloat = 4) -> Bool {
        let r = rect.standardized
        guard r.width >= 1, r.height >= 1 else { return false }
        return r.insetBy(dx: -max(0, tolerance), dy: -max(0, tolerance)).contains(point)
    }

    /// Hit-test a point against any editable annotation.
    public static func hitTest(annotation: Annotation, at point: CGPoint, tolerance: CGFloat = 10) -> Bool {
        switch annotation {
        case .rect(let r, _, let lw):
            return hitTestRect(point: point, rect: r, lineWidth: lw, tolerance: tolerance)
        case .ellipse(let r, _, let lw):
            return hitTestEllipse(point: point, rect: r, lineWidth: lw, tolerance: tolerance)
        case .arrow(let from, let to, _, let lw):
            return hitTestArrow(point: point, from: from, to: to, lineWidth: lw, tolerance: tolerance)
        case .pen(let points, _, let lw):
            return hitTestPen(point: point, points: points, lineWidth: lw, tolerance: tolerance)
        case .text(let string, let origin, _, let fontSize):
            return hitTestText(point: point, string: string, origin: origin, fontSize: fontSize, tolerance: max(6, tolerance * 0.8))
        case .step(_, let center, _, let diameter):
            return hitTestStep(point: point, center: center, diameter: diameter, tolerance: max(4, tolerance * 0.5))
        case .mosaic(let rect, _):
            return hitTestMosaic(point: point, rect: rect, tolerance: max(2, tolerance * 0.4))
        }
    }

    /// Compute a clamped translation delta so `boundingRect` stays inside `bounds` (handles oversized rects gracefully).
    public static func clampedTranslation(for boundingRect: CGRect, rawDelta: CGPoint, in bounds: CGRect) -> CGPoint {
        let loX = bounds.minX - boundingRect.minX
        let hiX = bounds.maxX - boundingRect.maxX
        let minDx = min(loX, hiX)
        let maxDx = max(loX, hiX)

        let loY = bounds.minY - boundingRect.minY
        let hiY = bounds.maxY - boundingRect.maxY
        let minDy = min(loY, hiY)
        let maxDy = max(loY, hiY)

        return CGPoint(
            x: min(max(rawDelta.x, minDx), maxDx),
            y: min(max(rawDelta.y, minDy), maxDy)
        )
    }

    private static func pointInPolygon(_ p: CGPoint, polygon: [CGPoint]) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let pi = polygon[i]
            let pj = polygon[j]
            let intersects = ((pi.y > p.y) != (pj.y > p.y))
                && (p.x < (pj.x - pi.x) * (p.y - pi.y) / (pj.y - pi.y) + pi.x)
            if intersects { inside.toggle() }
            j = i
        }
        return inside
    }

    private static func distanceToSegment(point p: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let vx = b.x - a.x
        let vy = b.y - a.y
        let lenSq = vx * vx + vy * vy
        guard lenSq > 0.0001 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * vx + (p.y - a.y) * vy) / lenSq))
        let projX = a.x + t * vx
        let projY = a.y + t * vy
        return hypot(p.x - projX, p.y - projY)
    }
}

/// Helper to read RGBA pixels with top-left origin.
struct PixelBuffer {
    let width: Int, height: Int
    var data: [UInt8]

    init?(image: CGImage) {
        width = image.width
        height = image.height
        guard width > 0, height > 0 else { return nil }
        data = [UInt8](repeating: 0, count: width * height * 4)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let preferredCS = (image.colorSpace?.model == .rgb ? image.colorSpace : nil)
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: preferredCS, bitmapInfo: bitmapInfo)
            ?? CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                         space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo)
        guard let ctx else { return nil }
        // CGContext memory row 0 corresponds to the visual top of the image.
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    func makeCGImage(matching image: CGImage) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let preferredCS = (image.colorSpace?.model == .rgb ? image.colorSpace : nil)
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        return data.withUnsafeBytes { raw in
            guard let cfData = CFDataCreate(nil, raw.bindMemory(to: UInt8.self).baseAddress, raw.count),
                  let provider = CGDataProvider(data: cfData) else {
                return nil
            }
            return CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: preferredCS,
                bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        }
    }

    func color(x: Int, y: Int) -> CGColor {
        let cx = min(max(x, 0), width - 1), cy = min(max(y, 0), height - 1)
        let off = (cy * width + cx) * 4
        let a = CGFloat(data[off + 3]) / 255
        let invA: CGFloat = a > 0.001 ? 1 / a : 0
        let r = min(1, CGFloat(data[off]) / 255 * invA)
        let g = min(1, CGFloat(data[off + 1]) / 255 * invA)
        let b = min(1, CGFloat(data[off + 2]) / 255 * invA)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGColor(colorSpace: cs, components: [r, g, b, a])!
    }

    func averageColor(x: Int, y: Int, width bw: Int, height bh: Int, colorSpace: CGColorSpace) -> CGColor {
        let x0 = max(0, x), y0 = max(0, y)
        let x1 = min(width, x + bw), y1 = min(height, y + bh)
        guard x1 > x0, y1 > y0 else {
            return CGColor(colorSpace: colorSpace, components: [0, 0, 0, 1])!
        }
        var sumR: Int = 0, sumG: Int = 0, sumB: Int = 0, sumA: Int = 0
        let count = (x1 - x0) * (y1 - y0)
        for py in y0..<y1 {
            let rowBase = py * width * 4
            for px in x0..<x1 {
                let off = rowBase + px * 4
                sumR += Int(data[off])
                sumG += Int(data[off + 1])
                sumB += Int(data[off + 2])
                sumA += Int(data[off + 3])
            }
        }
        let a = CGFloat(sumA) / CGFloat(count * 255)
        let invA: CGFloat = a > 0.001 ? 1 / a : 0
        let r = min(1, CGFloat(sumR) / CGFloat(count * 255) * invA)
        let g = min(1, CGFloat(sumG) / CGFloat(count * 255) * invA)
        let b = min(1, CGFloat(sumB) / CGFloat(count * 255) * invA)
        return CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
    }
}
