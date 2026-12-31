import XCTest
@testable import AlmaSnapCore

final class GeometryTests: XCTestCase {
    func testCGAppKitRoundTrip() {
        let primaryH: CGFloat = 1080
        let appKit = NSRect(x: 100, y: 200, width: 300, height: 150)
        let cg = cgRect(fromAppKit: appKit, primaryHeight: primaryH)
        XCTAssertEqual(cg.origin.x, 100)
        XCTAssertEqual(cg.origin.y, 1080 - 200 - 150)
        let back = appKitRect(fromCG: cg, primaryHeight: primaryH)
        XCTAssertEqual(back, appKit)
    }

    func testMultiDisplayNegativeAndRightCoordsRoundTrip() {
        let primaryH: CGFloat = 1080
        // Left secondary monitor (negative X)
        let leftAppKit = NSRect(x: -1920, y: 0, width: 1920, height: 1080)
        let leftCG = cgRect(fromAppKit: leftAppKit, primaryHeight: primaryH)
        XCTAssertEqual(leftCG, CGRect(x: -1920, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(appKitRect(fromCG: leftCG, primaryHeight: primaryH), leftAppKit)

        // Secondary monitor stacked above primary (AppKit y = 1080 -> CG y = -1440)
        let topAppKit = NSRect(x: 0, y: 1080, width: 2560, height: 1440)
        let topCG = cgRect(fromAppKit: topAppKit, primaryHeight: primaryH)
        XCTAssertEqual(topCG, CGRect(x: 0, y: -1440, width: 2560, height: 1440))
        XCTAssertEqual(appKitRect(fromCG: topCG, primaryHeight: primaryH), topAppKit)
    }

    func testNormalizedDrag() {
        let r = normalizedDragRect(from: CGPoint(x: 300, y: 400), to: CGPoint(x: 100, y: 150))
        XCTAssertEqual(r, CGRect(x: 100, y: 150, width: 200, height: 250))
    }

    func testSelectionPixelConversionPrimaryAndSecondary() {
        let primarySel = Selection(displayID: 1, rectCG: CGRect(x: 10, y: 20, width: 100, height: 50), scale: 2)
        XCTAssertEqual(primarySel.pixelRect, CGRect(x: 20, y: 40, width: 200, height: 100))
        XCTAssertEqual(primarySel.pixelWidth, 200)
        XCTAssertEqual(primarySel.pixelHeight, 100)

        // Left negative-X secondary display at (-1920, 0), 1x scale
        let leftSel = Selection(displayID: 2,
                                rectCG: CGRect(x: -1820, y: 50, width: 200, height: 100),
                                scale: 1,
                                displayOriginCG: CGPoint(x: -1920, y: 0))
        XCTAssertEqual(leftSel.pixelRect, CGRect(x: 100, y: 50, width: 200, height: 100))

        // Right secondary display at (1920, -200), 2x scale
        let rightSel = Selection(displayID: 3,
                                 rectCG: CGRect(x: 2020, y: -150, width: 100, height: 80),
                                 scale: 2,
                                 displayOriginCG: CGPoint(x: 1920, y: -200))
        XCTAssertEqual(rightSel.pixelRect, CGRect(x: 200, y: 100, width: 200, height: 160))
    }

    func testPixelAlignedViewRect() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let raw = CGRect(x: 10.3, y: 20.6, width: 100.4, height: 50.2)
        let aligned = pixelAlignedViewRect(raw, scale: 2, in: bounds)
        XCTAssertEqual((aligned.minX * 2).rounded(), aligned.minX * 2)
        XCTAssertEqual((aligned.minY * 2).rounded(), aligned.minY * 2)
        XCTAssertEqual((aligned.width * 2).rounded(), aligned.width * 2)
        XCTAssertEqual((aligned.height * 2).rounded(), aligned.height * 2)
    }

    func testPixelPoint() {
        XCTAssertEqual(pixelPoint(forViewPoint: CGPoint(x: 12, y: 34), scale: 2), CGPoint(x: 24, y: 68))
    }

    func testHexColor() {
        let cs = CGColorSpaceCreateDeviceRGB()
        var pixels: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255]
        let ctx = CGContext(data: &pixels, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let img = ctx.makeImage()!
        XCTAssertEqual(hexColor(at: CGPoint(x: 0, y: 0), in: img), "#FF0000")
        XCTAssertEqual(hexColor(at: CGPoint(x: 1, y: 0), in: img), "#00FF00")
        XCTAssertEqual(hexColor(at: CGPoint(x: 0, y: 1), in: img), "#0000FF")
        XCTAssertNil(hexColor(at: CGPoint(x: 5, y: 0), in: img))
    }

    func testRGBA() {
        let c = RGBA(hex: "#FF3B30")
        XCTAssertEqual(c.r, 1.0, accuracy: 0.005)
        XCTAssertEqual(c.g, 0x3B / 255.0, accuracy: 0.005)
        XCTAssertEqual(c.b, 0x30 / 255.0, accuracy: 0.005)
        XCTAssertEqual(c.a, 1.0, accuracy: 0.001)
        XCTAssertEqual(c.hexString, "#FF3B30")

        let alphaColor = RGBA(hex: "#00FF0080")
        XCTAssertEqual(alphaColor.g, 1.0, accuracy: 0.005)
        XCTAssertEqual(alphaColor.a, 0x80 / 255.0, accuracy: 0.005)
    }

    func testSelectionHitTargetCornersEdgesInteriorAndOutside() {
        let rect = CGRect(x: 100, y: 80, width: 200, height: 120)

        // Four corners (including slightly outside on the widened border)
        XCTAssertEqual(selectionHitTarget(at: CGPoint(x: 100, y: 80), for: rect), .topLeft)
        XCTAssertEqual(selectionHitTarget(at: CGPoint(x: 94, y: 74), for: rect), .topLeft)
        XCTAssertEqual(selectionHitTarget(at: CGPoint(x: 300, y: 80), for: rect), .topRight)
        XCTAssertEqual(selectionHitTarget(at: CGPoint(x: 305, y: 205), for: rect), .bottomRight)
        XCTAssertEqual(selectionHitTarget(at: CGPoint(x: 100, y: 200), for: rect), .bottomLeft)

        // Four edges
        XCTAssertEqual(selectionHitTarget(at: CGPoint(x: 200, y: 76), for: rect), .top)
        XCTAssertEqual(selectionHitTarget(at: CGPoint(x: 200, y: 204), for: rect), .bottom)
        XCTAssertEqual(selectionHitTarget(at: CGPoint(x: 96, y: 140), for: rect), .left)
        XCTAssertEqual(selectionHitTarget(at: CGPoint(x: 304, y: 140), for: rect), .right)

        // Interior & outside
        XCTAssertEqual(selectionHitTarget(at: CGPoint(x: 200, y: 140), for: rect), .inside)
        XCTAssertNil(selectionHitTarget(at: CGPoint(x: 50, y: 50), for: rect))
        XCTAssertNil(selectionHitTarget(at: CGPoint(x: 350, y: 140), for: rect))
    }

    func testResizedSelectionRectClampsToMinSizeAndBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 500, height: 400)
        let initial = CGRect(x: 100, y: 100, width: 100, height: 80)

        // Expand right & bottom
        let expanded = resizedSelectionRect(from: initial, handle: .bottomRight, delta: CGSize(width: 40, height: 25), in: bounds)
        XCTAssertEqual(expanded, CGRect(x: 100, y: 100, width: 140, height: 105))

        // Drag top-left past bounds origin -> clamped to 0, 0
        let clampedTopLeft = resizedSelectionRect(from: initial, handle: .topLeft, delta: CGSize(width: -200, height: -200), in: bounds)
        XCTAssertEqual(clampedTopLeft, CGRect(x: 0, y: 0, width: 200, height: 180))

        // Shrink left edge past right edge -> respects minSize = 8
        let minWidth = resizedSelectionRect(from: initial, handle: .left, delta: CGSize(width: 500, height: 0), minSize: 8, in: bounds)
        XCTAssertEqual(minWidth, CGRect(x: 192, y: 100, width: 8, height: 80))

        // Shrink top edge past bottom edge -> respects minSize = 8
        let minHeight = resizedSelectionRect(from: initial, handle: .top, delta: CGSize(width: 0, height: 500), minSize: 8, in: bounds)
        XCTAssertEqual(minHeight, CGRect(x: 100, y: 172, width: 100, height: 8))
    }

    func testMovedSelectionRectPreservesSizeAndClampsToBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 500, height: 400)
        let initial = CGRect(x: 100, y: 100, width: 120, height: 80)

        let moved = movedSelectionRect(from: initial, delta: CGSize(width: 50, height: -30), in: bounds)
        XCTAssertEqual(moved, CGRect(x: 150, y: 70, width: 120, height: 80))

        // Pushing past bottom-right clamps origin without shrinking width/height
        let clamped = movedSelectionRect(from: initial, delta: CGSize(width: 900, height: 900), in: bounds)
        XCTAssertEqual(clamped, CGRect(x: 380, y: 320, width: 120, height: 80))

        // Pushing past top-left clamps to (0, 0) without shrinking
        let clampedOrigin = movedSelectionRect(from: initial, delta: CGSize(width: -900, height: -900), in: bounds)
        XCTAssertEqual(clampedOrigin, CGRect(x: 0, y: 0, width: 120, height: 80))
    }

    func testPixelAlignedMovedRectDoesNotGrowSize() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let moved = CGRect(x: 50.25, y: 80.75, width: 100, height: 60)
        let aligned = pixelAlignedMovedRect(moved, scaleX: 2, scaleY: 2, in: bounds)
        XCTAssertEqual(aligned.width, 100)
        XCTAssertEqual(aligned.height, 60)
        XCTAssertEqual((aligned.minX * 2).rounded(), aligned.minX * 2)
        XCTAssertEqual((aligned.minY * 2).rounded(), aligned.minY * 2)
    }

    func testAppKitHitTargetAndResizedAppKitRect() {
        let rect = CGRect(x: 18, y: 24, width: 120, height: 100)

        // AppKit bottom-left coordinates: top is maxY (124), bottom is minY (24).
        XCTAssertEqual(appKitHitTarget(at: CGPoint(x: 18, y: 124), for: rect), .topLeft)
        XCTAssertEqual(appKitHitTarget(at: CGPoint(x: 78, y: 128), for: rect), .top)
        XCTAssertEqual(appKitHitTarget(at: CGPoint(x: 138, y: 124), for: rect), .topRight)
        XCTAssertEqual(appKitHitTarget(at: CGPoint(x: 142, y: 74), for: rect), .right)
        XCTAssertEqual(appKitHitTarget(at: CGPoint(x: 138, y: 24), for: rect), .bottomRight)
        XCTAssertEqual(appKitHitTarget(at: CGPoint(x: 78, y: 20), for: rect), .bottom)
        XCTAssertEqual(appKitHitTarget(at: CGPoint(x: 18, y: 24), for: rect), .bottomLeft)
        XCTAssertEqual(appKitHitTarget(at: CGPoint(x: 14, y: 74), for: rect), .left)
        XCTAssertEqual(appKitHitTarget(at: CGPoint(x: 78, y: 74), for: rect), .inside)
        XCTAssertNil(appKitHitTarget(at: CGPoint(x: 2, y: 2), for: rect))

        // Corner drag preserves aspect ratio (1.2) and keeps opposite corner anchored.
        let initial = CGRect(x: 100, y: 200, width: 120, height: 100)
        let cornerExpanded = resizedAppKitRect(
            from: initial,
            handle: .topRight,
            delta: CGSize(width: 60, height: 10)
        )
        XCTAssertEqual(cornerExpanded.minX, 100, accuracy: 0.001)
        XCTAssertEqual(cornerExpanded.minY, 200, accuracy: 0.001)
        XCTAssertEqual(cornerExpanded.width, 180, accuracy: 0.001)
        XCTAssertEqual(cornerExpanded.height, 150, accuracy: 0.001)

        let topLeftExpanded = resizedAppKitRect(
            from: initial,
            handle: .topLeft,
            delta: CGSize(width: -60, height: 10)
        )
        XCTAssertEqual(topLeftExpanded.maxX, initial.maxX, accuracy: 0.001)
        XCTAssertEqual(topLeftExpanded.minY, initial.minY, accuracy: 0.001)
        XCTAssertEqual(topLeftExpanded.width, 180, accuracy: 0.001)
        XCTAssertEqual(topLeftExpanded.height, 150, accuracy: 0.001)

        // Shrinking a corner clamps to minSide while preserving aspect ratio.
        let cornerMin = resizedAppKitRect(
            from: initial,
            handle: .bottomRight,
            delta: CGSize(width: -200, height: 200),
            minSide: 40
        )
        XCTAssertEqual(cornerMin.minX, initial.minX, accuracy: 0.001)
        XCTAssertEqual(cornerMin.maxY, initial.maxY, accuracy: 0.001)
        XCTAssertEqual(cornerMin.height, 40, accuracy: 0.001)
        XCTAssertEqual(cornerMin.width, 48, accuracy: 0.001)

        // Edge drag with fixed aspect ratio scales symmetrically from the opposite edge center.
        let rightEdgeProportional = resizedAppKitRect(
            from: initial,
            handle: .right,
            delta: CGSize(width: 60, height: 30)
        )
        XCTAssertEqual(rightEdgeProportional.minX, 100, accuracy: 0.001)
        XCTAssertEqual(rightEdgeProportional.midY, initial.midY, accuracy: 0.001)
        XCTAssertEqual(rightEdgeProportional.width, 180, accuracy: 0.001)
        XCTAssertEqual(rightEdgeProportional.height, 150, accuracy: 0.001)

        let bottomEdgeProportional = resizedAppKitRect(
            from: initial,
            handle: .bottom,
            delta: CGSize(width: 20, height: -50)
        )
        XCTAssertEqual(bottomEdgeProportional.maxY, initial.maxY, accuracy: 0.001)
        XCTAssertEqual(bottomEdgeProportional.midX, initial.midX, accuracy: 0.001)
        XCTAssertEqual(bottomEdgeProportional.width, 180, accuracy: 0.001)
        XCTAssertEqual(bottomEdgeProportional.height, 150, accuracy: 0.001)
    }

    func testScaledAppKitRectAnchorAndClamping() {
        let initial = CGRect(x: 100, y: 200, width: 120, height: 100)

        // Default center zoom preserves center and aspect ratio.
        let zoomedCenter = scaledAppKitRect(from: initial, scaleFactor: 1.5)
        XCTAssertEqual(zoomedCenter.midX, initial.midX, accuracy: 0.001)
        XCTAssertEqual(zoomedCenter.midY, initial.midY, accuracy: 0.001)
        XCTAssertEqual(zoomedCenter.width, 180, accuracy: 0.001)
        XCTAssertEqual(zoomedCenter.height, 150, accuracy: 0.001)

        // Anchored zoom keeps the anchor at the exact same relative position inside the rect.
        let anchor = CGPoint(x: 130, y: 225) // (25%, 25%) inside initial
        let zoomedAnchor = scaledAppKitRect(from: initial, scaleFactor: 2.0, anchor: anchor)
        XCTAssertEqual(zoomedAnchor.width, 240, accuracy: 0.001)
        XCTAssertEqual(zoomedAnchor.height, 200, accuracy: 0.001)
        XCTAssertEqual((anchor.x - zoomedAnchor.minX) / zoomedAnchor.width, 0.25, accuracy: 0.0001)
        XCTAssertEqual((anchor.y - zoomedAnchor.minY) / zoomedAnchor.height, 0.25, accuracy: 0.0001)

        // Clamps down to minSide while preserving aspect ratio (1.2).
        let minClamped = scaledAppKitRect(from: initial, scaleFactor: 0.05, minSide: 40)
        XCTAssertEqual(minClamped.height, 40, accuracy: 0.001)
        XCTAssertEqual(minClamped.width, 48, accuracy: 0.001)

        // Clamps up to maxSide while preserving aspect ratio.
        let maxClamped = scaledAppKitRect(from: initial, scaleFactor: 100, maxSide: 600)
        XCTAssertEqual(maxClamped.width, 600, accuracy: 0.001)
        XCTAssertEqual(maxClamped.height, 500, accuracy: 0.001)

        // Invalid scale factors are safely ignored.
        XCTAssertEqual(scaledAppKitRect(from: initial, scaleFactor: 0), initial)
        XCTAssertEqual(scaledAppKitRect(from: initial, scaleFactor: -1), initial)
        XCTAssertEqual(scaledAppKitRect(from: initial, scaleFactor: .nan), initial)
    }

    func testClipboardPinRectPlacementScalingAndCascading() {
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)

        // 1. Standard @2x screenshot fits naturally at 1:1 point size and centers in visible frame.
        let natural = clipboardPinRectCG(
            pixelWidth: 800,
            pixelHeight: 600,
            screenVisibleFrameCG: visible,
            screenScale: 2
        )
        XCTAssertEqual(natural.width, 400, accuracy: 0.5)
        XCTAssertEqual(natural.height, 300, accuracy: 0.5)
        XCTAssertEqual(natural.midX, visible.midX, accuracy: 1.0)
        XCTAssertEqual(natural.midY, visible.midY, accuracy: 1.0)

        // 2. Oversized image scales down proportionally to stay within 80% of visible bounds.
        let oversized = clipboardPinRectCG(
            pixelWidth: 4000,
            pixelHeight: 3000,
            screenVisibleFrameCG: visible,
            screenScale: 2,
            maxScreenRatio: 0.80
        )
        XCTAssertLessThanOrEqual(oversized.width, visible.width * 0.80 + 1)
        XCTAssertLessThanOrEqual(oversized.height, visible.height * 0.80 + 1)
        XCTAssertEqual(oversized.width / oversized.height, 4.0 / 3.0, accuracy: 0.01)

        // 3. Consecutive clipboard pins cascade when another pin already occupies the centered origin.
        let cascaded = clipboardPinRectCG(
            pixelWidth: 800,
            pixelHeight: 600,
            screenVisibleFrameCG: visible,
            screenScale: 2,
            existingOriginsCG: [natural.origin],
            cascadeStep: 24
        )
        XCTAssertEqual(cascaded.origin.x, natural.origin.x + 24, accuracy: 0.5)
        XCTAssertEqual(cascaded.origin.y, natural.origin.y + 24, accuracy: 0.5)

        // 4. Preferred screenshot origin is used and clamped inside the visible frame.
        let placed = clipboardPinRectCG(
            pixelWidth: 800,
            pixelHeight: 600,
            screenVisibleFrameCG: visible,
            screenScale: 2,
            preferredOriginCG: CGPoint(x: 120, y: 80)
        )
        XCTAssertEqual(placed.origin.x, 120, accuracy: 0.5)
        XCTAssertEqual(placed.origin.y, 80, accuracy: 0.5)

        let clamped = clipboardPinRectCG(
            pixelWidth: 800,
            pixelHeight: 600,
            screenVisibleFrameCG: visible,
            screenScale: 2,
            preferredOriginCG: CGPoint(x: 2000, y: -40)
        )
        XCTAssertEqual(clamped.origin.x, visible.maxX - clamped.width, accuracy: 0.5)
        XCTAssertEqual(clamped.origin.y, visible.minY, accuracy: 0.5)
    }

    func testHexColorRejectsNonFiniteAndNegativeCoordinates() {
        let cs = CGColorSpaceCreateDeviceRGB()
        var pixels: [UInt8] = [255, 0, 0, 255]
        let ctx = CGContext(
            data: &pixels,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let img = ctx.makeImage()!

        XCTAssertNil(hexColor(at: CGPoint(x: CGFloat.nan, y: 0), in: img))
        XCTAssertNil(hexColor(at: CGPoint(x: 0, y: CGFloat.nan), in: img))
        XCTAssertNil(hexColor(at: CGPoint(x: CGFloat.infinity, y: 0), in: img))
        XCTAssertNil(hexColor(at: CGPoint(x: 0, y: -CGFloat.infinity), in: img))
        XCTAssertNil(hexColor(at: CGPoint(x: -0.5, y: 0), in: img))
        XCTAssertNil(hexColor(at: CGPoint(x: 0, y: -0.5), in: img))
        XCTAssertNil(hexColor(at: CGPoint(x: -1, y: -1), in: img))
    }

    func testHexColorConvertsDisplayP3ToSRGB() throws {
        guard let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let p3Space = CGColorSpace(name: CGColorSpace.displayP3) else {
            throw XCTSkip("Required RGB color spaces are unavailable")
        }
        let components: [CGFloat] = [0.2, 0.6, 0.8, 1.0]
        guard let sourceColor = CGColor(colorSpace: sRGBSpace, components: components) else {
            XCTFail("Failed to create source sRGB color")
            return
        }

        func renderedHex(in colorSpace: CGColorSpace) throws -> String {
            var pixels = [UInt8](repeating: 0, count: 4)
            guard let ctx = CGContext(
                data: &pixels,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                throw XCTSkip("Failed to create 1x1 CGContext")
            }
            ctx.setFillColor(sourceColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard let image = ctx.makeImage(),
                  let hex = hexColor(at: CGPoint(x: 0, y: 0), in: image) else {
                XCTFail("Failed to sample rendered pixel")
                return ""
            }
            return hex
        }

        let sRGBHex = try renderedHex(in: sRGBSpace)
        let p3Hex = try renderedHex(in: p3Space)
        XCTAssertEqual(sRGBHex, "#3399CC")

        func channels(_ hex: String) -> [Int] {
            let digits = Array(hex.dropFirst())
            return stride(from: 0, to: digits.count, by: 2).map { index in
                Int(String(digits[index..<index + 2]), radix: 16) ?? -1
            }
        }
        let sRGBChannels = channels(sRGBHex)
        let p3Channels = channels(p3Hex)
        XCTAssertEqual(sRGBChannels.count, 3)
        XCTAssertEqual(p3Channels.count, 3)
        for channel in 0..<3 {
            XCTAssertLessThanOrEqual(
                abs(sRGBChannels[channel] - p3Channels[channel]),
                1,
                "Display P3 pixel should convert to sRGB (\(sRGBHex) vs \(p3Hex))"
            )
        }
    }
}
