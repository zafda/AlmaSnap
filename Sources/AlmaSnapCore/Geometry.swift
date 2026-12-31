import Foundation
import CoreGraphics
import AppKit

/// Information about one captured display, in both point (CG global) and pixel space.
public struct DisplayInfo: @unchecked Sendable {
    public let displayID: CGDirectDisplayID
    /// Display bounds in CG global points (origin top-left of primary display, y down).
    public let frameCG: CGRect
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let scale: CGFloat
    public let image: CGImage
    /// Front-to-back Z-ordered selectable windows intersecting this display (in CG global points).
    public let windows: [WindowCandidate]

    public init(
        displayID: CGDirectDisplayID,
        frameCG: CGRect,
        pixelWidth: Int,
        pixelHeight: Int,
        scale: CGFloat,
        image: CGImage,
        windows: [WindowCandidate] = []
    ) {
        self.displayID = displayID
        self.frameCG = frameCG
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.scale = scale
        self.image = image
        self.windows = windows
    }

    /// Actual horizontal/vertical pixels-per-point derived from the captured image, falling back to `scale`.
    public var effectiveScaleX: CGFloat {
        frameCG.width > 0 ? CGFloat(image.width) / frameCG.width : max(1, scale)
    }
    public var effectiveScaleY: CGFloat {
        frameCG.height > 0 ? CGFloat(image.height) / frameCG.height : max(1, scale)
    }
}

/// A locked selection on a single display.
public struct Selection: Equatable {
    public var displayID: CGDirectDisplayID
    /// In CG global points.
    public var rectCG: CGRect
    /// Origin of the owning display in CG global points (default .zero for primary display).
    public var displayOriginCG: CGPoint
    /// Image pixel scale of the display.
    public var scale: CGFloat

    public init(displayID: CGDirectDisplayID, rectCG: CGRect, scale: CGFloat, displayOriginCG: CGPoint = .zero) {
        self.displayID = displayID
        self.rectCG = rectCG
        self.scale = scale
        self.displayOriginCG = displayOriginCG
    }

    /// Rect in the display's local image pixel space (top-left origin).
    public var pixelRect: CGRect {
        let localX = rectCG.minX - displayOriginCG.x
        let localY = rectCG.minY - displayOriginCG.y
        return CGRect(x: localX * scale, y: localY * scale,
                      width: rectCG.width * scale, height: rectCG.height * scale)
    }
    public var pixelWidth: Int { Int((rectCG.width * scale).rounded()) }
    public var pixelHeight: Int { Int((rectCG.height * scale).rounded()) }
}

/// Convert an AppKit (bottom-left origin) rect to CG global (top-left origin) using the primary screen height.
public func cgRect(fromAppKit r: NSRect, primaryHeight: CGFloat) -> CGRect {
    CGRect(x: r.origin.x, y: primaryHeight - r.origin.y - r.size.height, width: r.size.width, height: r.size.height)
}

/// Convert a CG global (top-left origin) rect to AppKit coordinates.
public func appKitRect(fromCG r: CGRect, primaryHeight: CGFloat) -> NSRect {
    NSRect(x: r.origin.x, y: primaryHeight - r.origin.y - r.size.height, width: r.size.width, height: r.size.height)
}

/// Normalize a drag rectangle (start -> end) to a non-negative rect.
public func normalizedDragRect(from a: CGPoint, to b: CGPoint) -> CGRect {
    CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
}

/// Convert a view point (overlay view covering a whole screen, flipped=true, origin at top-left of the screen)
/// into pixel coordinates on the display's captured image.
public func pixelPoint(forViewPoint p: CGPoint, scale: CGFloat) -> CGPoint {
    CGPoint(x: p.x * scale, y: p.y * scale)
}

/// Pixel rect for a rect given in the overlay view's coordinate space (top-left origin).
public func pixelRect(forViewRect r: CGRect, scale: CGFloat) -> CGRect {
    CGRect(x: r.origin.x * scale, y: r.origin.y * scale, width: r.width * scale, height: r.height * scale)
}

/// Snap a view-space rect to the physical pixel grid so cropped image size matches view rect * scale cleanly.
public func pixelAlignedViewRect(_ r: CGRect, scale: CGFloat, in bounds: CGRect) -> CGRect {
    let s = max(1, scale)
    let minX = (r.minX * s).rounded(.down) / s
    let minY = (r.minY * s).rounded(.down) / s
    let maxX = (r.maxX * s).rounded(.up) / s
    let maxY = (r.maxY * s).rounded(.up) / s
    let aligned = CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    return aligned.intersection(bounds)
}

/// Interactive hit regions on a locked selection rectangle.
public enum SelectionHitTarget: Equatable, Hashable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left
    case inside

    public var isResizeHandle: Bool {
        self != .inside
    }
}

/// Shared 8-way resize cursor provider (native `frameResize` on macOS 15+, custom diagonal fallback on macOS 14).
public enum ResizeCursors {
    @MainActor
    private static let nwseFallbackCursor: NSCursor = makeDiagonalResizeCursor(nwse: true)
    @MainActor
    private static let neswFallbackCursor: NSCursor = makeDiagonalResizeCursor(nwse: false)

    /// Return the resize cursor matching `target`, or `insideCursor` when targeting `.inside`.
    @MainActor
    public static func cursor(for target: SelectionHitTarget, inside insideCursor: NSCursor = .openHand) -> NSCursor {
        if #available(macOS 15.0, *) {
            switch target {
            case .topLeft: return .frameResize(position: .topLeft, directions: .all)
            case .topRight: return .frameResize(position: .topRight, directions: .all)
            case .bottomLeft: return .frameResize(position: .bottomLeft, directions: .all)
            case .bottomRight: return .frameResize(position: .bottomRight, directions: .all)
            case .top: return .frameResize(position: .top, directions: .all)
            case .bottom: return .frameResize(position: .bottom, directions: .all)
            case .left: return .frameResize(position: .left, directions: .all)
            case .right: return .frameResize(position: .right, directions: .all)
            case .inside: return insideCursor
            }
        }
        switch target {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        case .topLeft, .bottomRight: return nwseFallbackCursor
        case .topRight, .bottomLeft: return neswFallbackCursor
        case .inside: return insideCursor
        }
    }

    private static func makeDiagonalResizeCursor(nwse: Bool) -> NSCursor {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return true }
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.rotate(by: nwse ? (-.pi / 4) : (.pi / 4))

            let path = CGMutablePath()
            // Double-headed arrow along X axis before rotation
            path.move(to: CGPoint(x: -7, y: 0))
            path.addLine(to: CGPoint(x: -3, y: 3.5))
            path.addLine(to: CGPoint(x: -3, y: 1.2))
            path.addLine(to: CGPoint(x: 3, y: 1.2))
            path.addLine(to: CGPoint(x: 3, y: 3.5))
            path.addLine(to: CGPoint(x: 7, y: 0))
            path.addLine(to: CGPoint(x: 3, y: -3.5))
            path.addLine(to: CGPoint(x: 3, y: -1.2))
            path.addLine(to: CGPoint(x: -3, y: -1.2))
            path.addLine(to: CGPoint(x: -3, y: -3.5))
            path.closeSubpath()

            ctx.addPath(path)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(2.2)
            ctx.setLineJoin(.round)
            ctx.strokePath()

            ctx.addPath(path)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: 9, y: 9))
    }
}

/// Hit-test a point (in AppKit bottom-left coordinates) against a rect's corners, edges, and interior.
public func appKitHitTarget(
    at point: CGPoint,
    for rect: CGRect,
    handleRadius: CGFloat = 6,
    outerEdgeTolerance: CGFloat = 6,
    innerEdgeTolerance: CGFloat = 5
) -> SelectionHitTarget? {
    let flippedPoint = CGPoint(x: point.x, y: rect.minY + rect.maxY - point.y)
    return selectionHitTarget(
        at: flippedPoint,
        for: rect,
        handleRadius: handleRadius,
        outerEdgeTolerance: outerEdgeTolerance,
        innerEdgeTolerance: innerEdgeTolerance
    )
}

/// Compute a proportionally resized rect in AppKit (bottom-left origin) coordinates from `initial`
/// when dragging `handle` by `delta`, anchored on the opposite corner or opposite edge center.
public func resizedAppKitRect(
    from initial: CGRect,
    handle: SelectionHitTarget,
    delta: CGSize,
    minSide: CGFloat = 40,
    maxSide: CGFloat = 8000
) -> CGRect {
    guard initial.width > 0, initial.height > 0, handle.isResizeHandle else {
        return initial
    }

    let effectiveMinW = max(20, min(minSide, initial.width))
    let effectiveMinH = max(20, min(minSide, initial.height))
    let effectiveMaxW = max(initial.width, maxSide)
    let effectiveMaxH = max(initial.height, maxSide)

    let minScale = min(1, max(effectiveMinW / initial.width, effectiveMinH / initial.height))
    let maxScale = max(1, min(effectiveMaxW / initial.width, effectiveMaxH / initial.height))

    let rawScale: CGFloat
    switch handle {
    case .topRight:
        let sx = (initial.width + delta.width) / initial.width
        let sy = (initial.height + delta.height) / initial.height
        rawScale = abs(sx - 1) >= abs(sy - 1) ? sx : sy
    case .topLeft:
        let sx = (initial.width - delta.width) / initial.width
        let sy = (initial.height + delta.height) / initial.height
        rawScale = abs(sx - 1) >= abs(sy - 1) ? sx : sy
    case .bottomRight:
        let sx = (initial.width + delta.width) / initial.width
        let sy = (initial.height - delta.height) / initial.height
        rawScale = abs(sx - 1) >= abs(sy - 1) ? sx : sy
    case .bottomLeft:
        let sx = (initial.width - delta.width) / initial.width
        let sy = (initial.height - delta.height) / initial.height
        rawScale = abs(sx - 1) >= abs(sy - 1) ? sx : sy
    case .left:
        rawScale = (initial.width - delta.width) / initial.width
    case .right:
        rawScale = (initial.width + delta.width) / initial.width
    case .top:
        rawScale = (initial.height + delta.height) / initial.height
    case .bottom:
        rawScale = (initial.height - delta.height) / initial.height
    case .inside:
        rawScale = 1
    }

    let scale = min(maxScale, max(minScale, rawScale))
    let newW = initial.width * scale
    let newH = initial.height * scale

    switch handle {
    case .topRight:
        return CGRect(x: initial.minX, y: initial.minY, width: newW, height: newH)
    case .topLeft:
        return CGRect(x: initial.maxX - newW, y: initial.minY, width: newW, height: newH)
    case .bottomRight:
        return CGRect(x: initial.minX, y: initial.maxY - newH, width: newW, height: newH)
    case .bottomLeft:
        return CGRect(x: initial.maxX - newW, y: initial.maxY - newH, width: newW, height: newH)
    case .left:
        return CGRect(x: initial.maxX - newW, y: initial.midY - newH / 2, width: newW, height: newH)
    case .right:
        return CGRect(x: initial.minX, y: initial.midY - newH / 2, width: newW, height: newH)
    case .top:
        return CGRect(x: initial.midX - newW / 2, y: initial.minY, width: newW, height: newH)
    case .bottom:
        return CGRect(x: initial.midX - newW / 2, y: initial.maxY - newH, width: newW, height: newH)
    case .inside:
        return initial
    }
}

/// Compute a proportionally zoomed rect in AppKit (bottom-left origin) coordinates around `anchor`
/// (defaults to `initial`'s center when nil), keeping aspect ratio intact and clamping sides to `[minSide, maxSide]`.
public func scaledAppKitRect(
    from initial: CGRect,
    scaleFactor: CGFloat,
    anchor: CGPoint? = nil,
    minSide: CGFloat = 40,
    maxSide: CGFloat = 8000
) -> CGRect {
    guard initial.width > 0, initial.height > 0,
          scaleFactor.isFinite, scaleFactor > 0 else {
        return initial
    }

    let effectiveMinW = max(20, min(minSide, initial.width))
    let effectiveMinH = max(20, min(minSide, initial.height))
    let effectiveMaxW = max(initial.width, maxSide)
    let effectiveMaxH = max(initial.height, maxSide)

    let minScale = min(1, max(effectiveMinW / initial.width, effectiveMinH / initial.height))
    let maxScale = max(1, min(effectiveMaxW / initial.width, effectiveMaxH / initial.height))
    let clampedScale = min(maxScale, max(minScale, scaleFactor))

    let pivot = anchor ?? CGPoint(x: initial.midX, y: initial.midY)
    let newW = initial.width * clampedScale
    let newH = initial.height * clampedScale
    let newX = pivot.x - (pivot.x - initial.minX) * clampedScale
    let newY = pivot.y - (pivot.y - initial.minY) * clampedScale
    return CGRect(x: newX, y: newY, width: newW, height: newH)
}

/// Compute the initial CG-space placement rect for a clipboard image on a screen's visible frame.
/// - Preserves aspect ratio and natural point size (`pixelSize / screenScale`).
/// - Scales down proportionally when larger than `maxScreenRatio` of the screen's visible area.
/// - Places the pin at `preferredOriginCG` when provided; otherwise centers on the screen.
/// - Cascades slightly if another pinned window already occupies the exact same origin.
public func clipboardPinRectCG(
    pixelWidth: Int,
    pixelHeight: Int,
    screenVisibleFrameCG: CGRect,
    screenScale: CGFloat,
    maxScreenRatio: CGFloat = 0.80,
    existingOriginsCG: [CGPoint] = [],
    cascadeStep: CGFloat = 24,
    preferredOriginCG: CGPoint? = nil
) -> CGRect {
    let scale = max(1, screenScale)
    var w = max(1, CGFloat(pixelWidth) / scale)
    var h = max(1, CGFloat(pixelHeight) / scale)

    let maxW = max(40, screenVisibleFrameCG.width * maxScreenRatio)
    let maxH = max(40, screenVisibleFrameCG.height * maxScreenRatio)
    if w > maxW || h > maxH {
        let factor = min(maxW / w, maxH / h)
        w = max(1, w * factor)
        h = max(1, h * factor)
    }

    w = w.rounded()
    h = h.rounded()

    var x: CGFloat
    var y: CGFloat
    if let preferredOriginCG {
        x = preferredOriginCG.x.rounded()
        y = preferredOriginCG.y.rounded()
    } else {
        x = (screenVisibleFrameCG.midX - w / 2).rounded()
        y = (screenVisibleFrameCG.midY - h / 2).rounded()
    }

    let maxX = max(screenVisibleFrameCG.minX, screenVisibleFrameCG.maxX - w)
    let maxY = max(screenVisibleFrameCG.minY, screenVisibleFrameCG.maxY - h)
    x = min(max(x, screenVisibleFrameCG.minX), maxX)
    y = min(max(y, screenVisibleFrameCG.minY), maxY)

    if cascadeStep > 0, !existingOriginsCG.isEmpty {
        var attempts = 0
        while attempts < 12 && existingOriginsCG.contains(where: { abs($0.x - x) < 4 && abs($0.y - y) < 4 }) {
            let nextX = x + cascadeStep
            let nextY = y + cascadeStep
            if nextX <= maxX && nextY <= maxY {
                x = nextX
                y = nextY
            } else {
                break
            }
            attempts += 1
        }
    }

    return CGRect(x: x, y: y, width: max(1, w), height: max(1, h))
}

/// Hit-test a point (in OverlayView top-left coordinates) against a selection rect's corners, edges, and interior.
public func selectionHitTarget(
    at point: CGPoint,
    for rect: CGRect,
    handleRadius: CGFloat = 9,
    outerEdgeTolerance: CGFloat = 9,
    innerEdgeTolerance: CGFloat = 5
) -> SelectionHitTarget? {
    guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }

    // 1. Corners take highest priority; pick the nearest hit corner for small selections.
    let corners: [(SelectionHitTarget, CGPoint)] = [
        (.topLeft, CGPoint(x: rect.minX, y: rect.minY)),
        (.topRight, CGPoint(x: rect.maxX, y: rect.minY)),
        (.bottomRight, CGPoint(x: rect.maxX, y: rect.maxY)),
        (.bottomLeft, CGPoint(x: rect.minX, y: rect.maxY))
    ]
    var bestCorner: (target: SelectionHitTarget, dist: CGFloat)?
    for (target, c) in corners {
        if abs(point.x - c.x) <= handleRadius && abs(point.y - c.y) <= handleRadius {
            let d = hypot(point.x - c.x, point.y - c.y)
            if bestCorner == nil || d < bestCorner!.dist {
                bestCorner = (target, d)
            }
        }
    }
    if let bestCorner { return bestCorner.target }

    // 2. Edges; shrink inner tolerance on tiny selections so the interior remains draggable.
    let effectiveInnerX = min(innerEdgeTolerance, max(1, rect.width / 4))
    let effectiveInnerY = min(innerEdgeTolerance, max(1, rect.height / 4))
    let withinHoriz = point.x >= rect.minX - outerEdgeTolerance && point.x <= rect.maxX + outerEdgeTolerance
    let withinVert = point.y >= rect.minY - outerEdgeTolerance && point.y <= rect.maxY + outerEdgeTolerance

    var bestEdge: (target: SelectionHitTarget, dist: CGFloat)?
    let considerEdge: (SelectionHitTarget, CGFloat) -> Void = { target, dist in
        if bestEdge == nil || dist < bestEdge!.dist {
            bestEdge = (target, dist)
        }
    }

    if withinHoriz && point.y >= rect.minY - outerEdgeTolerance && point.y <= rect.minY + effectiveInnerY {
        considerEdge(.top, abs(point.y - rect.minY))
    }
    if withinHoriz && point.y >= rect.maxY - effectiveInnerY && point.y <= rect.maxY + outerEdgeTolerance {
        considerEdge(.bottom, abs(point.y - rect.maxY))
    }
    if withinVert && point.x >= rect.minX - outerEdgeTolerance && point.x <= rect.minX + effectiveInnerX {
        considerEdge(.left, abs(point.x - rect.minX))
    }
    if withinVert && point.x >= rect.maxX - effectiveInnerX && point.x <= rect.maxX + outerEdgeTolerance {
        considerEdge(.right, abs(point.x - rect.maxX))
    }
    if let bestEdge { return bestEdge.target }

    // 3. Interior
    if rect.contains(point) {
        return .inside
    }
    return nil
}

/// Compute a resized selection rect from `initial` when dragging `handle` by `delta`,
/// clamped within `bounds` and never smaller than `minSize` in either dimension.
public func resizedSelectionRect(
    from initial: CGRect,
    handle: SelectionHitTarget,
    delta: CGSize,
    minSize: CGFloat = 8,
    in bounds: CGRect
) -> CGRect {
    var minX = initial.minX
    var maxX = initial.maxX
    var minY = initial.minY
    var maxY = initial.maxY

    switch handle {
    case .topLeft, .left, .bottomLeft:
        minX = min(max(initial.minX + delta.width, bounds.minX), initial.maxX - minSize)
    case .topRight, .right, .bottomRight:
        maxX = max(min(initial.maxX + delta.width, bounds.maxX), initial.minX + minSize)
    case .top, .bottom, .inside:
        break
    }

    switch handle {
    case .topLeft, .top, .topRight:
        minY = min(max(initial.minY + delta.height, bounds.minY), initial.maxY - minSize)
    case .bottomLeft, .bottom, .bottomRight:
        maxY = max(min(initial.maxY + delta.height, bounds.maxY), initial.minY + minSize)
    case .left, .right, .inside:
        break
    }

    return CGRect(x: minX, y: minY, width: max(minSize, maxX - minX), height: max(minSize, maxY - minY))
}

/// Compute a moved selection rect from `initial` shifted by `delta`, preserving exact size and clamping inside `bounds`.
public func movedSelectionRect(
    from initial: CGRect,
    delta: CGSize,
    in bounds: CGRect
) -> CGRect {
    let w = min(initial.width, bounds.width)
    let h = min(initial.height, bounds.height)
    let maxOriginX = max(bounds.minX, bounds.maxX - w)
    let maxOriginY = max(bounds.minY, bounds.maxY - h)
    let newX = min(max(initial.origin.x + delta.width, bounds.minX), maxOriginX)
    let newY = min(max(initial.origin.y + delta.height, bounds.minY), maxOriginY)
    return CGRect(x: newX, y: newY, width: w, height: h)
}

/// Snap a resized selection rect to physical pixels using nearest rounding while enforcing `minSize` and `bounds`.
public func pixelAlignedResizedRect(
    _ rect: CGRect,
    scaleX: CGFloat,
    scaleY: CGFloat,
    minSize: CGFloat = 8,
    in bounds: CGRect
) -> CGRect {
    let sx = max(1, scaleX)
    let sy = max(1, scaleY)
    var minX = max(bounds.minX, (rect.minX * sx).rounded() / sx)
    var minY = max(bounds.minY, (rect.minY * sy).rounded() / sy)
    var maxX = min(bounds.maxX, (rect.maxX * sx).rounded() / sx)
    var maxY = min(bounds.maxY, (rect.maxY * sy).rounded() / sy)

    if maxX - minX < minSize {
        if minX + minSize <= bounds.maxX {
            maxX = minX + minSize
        } else {
            minX = max(bounds.minX, bounds.maxX - minSize)
            maxX = bounds.maxX
        }
    }
    if maxY - minY < minSize {
        if minY + minSize <= bounds.maxY {
            maxY = minY + minSize
        } else {
            minY = max(bounds.minY, bounds.maxY - minSize)
            maxY = bounds.maxY
        }
    }
    return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY)).intersection(bounds)
}

/// Snap a moved selection rect's origin to physical pixels while strictly preserving its width and height.
public func pixelAlignedMovedRect(
    _ rect: CGRect,
    scaleX: CGFloat,
    scaleY: CGFloat,
    in bounds: CGRect
) -> CGRect {
    let sx = max(1, scaleX)
    let sy = max(1, scaleY)
    let w = min(rect.width, bounds.width)
    let h = min(rect.height, bounds.height)
    let maxOriginX = max(bounds.minX, bounds.maxX - w)
    let maxOriginY = max(bounds.minY, bounds.maxY - h)
    let snappedX = (rect.origin.x * sx).rounded() / sx
    let snappedY = (rect.origin.y * sy).rounded() / sy
    let x = min(max(snappedX, bounds.minX), maxOriginX)
    let y = min(max(snappedY, bounds.minY), maxOriginY)
    return CGRect(x: x, y: y, width: w, height: h)
}

/// Standard sRGB hex string from a CGImage pixel (#RRGGBB).
public func hexColor(at point: CGPoint, in image: CGImage) -> String? {
    guard point.x.isFinite, point.y.isFinite, point.x >= 0, point.y >= 0 else { return nil }
    let flooredX = floor(point.x), flooredY = floor(point.y)
    guard flooredX < CGFloat(image.width), flooredY < CGFloat(image.height) else { return nil }
    let x = Int(flooredX), y = Int(flooredY)
    guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
    let cropRect = CGRect(x: x, y: y, width: 1, height: 1)
    guard let one = image.cropping(to: cropRect) else { return nil }
    var px = [UInt8](repeating: 0, count: 4)
    // Convert into standard sRGB so Display P3 captures also yield canonical 8-bit sRGB hex values.
    let targetCS = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                              space: targetCS,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return String(format: "#%02X%02X%02X", px[0], px[1], px[2])
}
