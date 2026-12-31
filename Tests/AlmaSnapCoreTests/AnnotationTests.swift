import XCTest
import CoreGraphics
@testable import AlmaSnapCore

final class AnnotationTests: XCTestCase {
    func makeImage(width: Int = 100, height: Int = 80, colorSpace: CGColorSpace? = nil) -> CGImage {
        let cs = colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0, 0, 0, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // white stripe on left half
        ctx.setFillColor(CGColor(colorSpace: cs, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return ctx.makeImage()!
    }

    func pixel(_ img: CGImage, x: Int, y: Int) -> (UInt8, UInt8, UInt8) {
        let buf = PixelBuffer(image: img)!
        let c = buf.color(x: x, y: y)
        let comps = c.components!
        return (UInt8((comps[0] * 255).rounded()), UInt8((comps[1] * 255).rounded()), UInt8((comps[2] * 255).rounded()))
    }

    func testCrop() {
        let img = makeImage()
        let c = AnnotationRenderer.crop(img, to: CGRect(x: 10, y: 10, width: 20, height: 15))
        XCTAssertEqual(c?.width, 20)
        XCTAssertEqual(c?.height, 15)
        XCTAssertNil(AnnotationRenderer.crop(img, to: CGRect(x: 500, y: 500, width: 10, height: 10)))
    }

    func testCropMaterializesIndependentBitmapAndPreservesColorSpace() {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let large = makeImage(width: 1200, height: 800, colorSpace: p3)
        guard let cropped = AnnotationRenderer.crop(large, to: CGRect(x: 580, y: 100, width: 40, height: 30)) else {
            return XCTFail("Expected cropped image")
        }
        XCTAssertEqual(cropped.width, 40)
        XCTAssertEqual(cropped.height, 30)
        XCTAssertEqual(cropped.colorSpace?.name, CGColorSpace.displayP3)
        // A raw CGImage.cropping(to:) retains the full 1200*4 = 4800 byte row stride of the parent image;
        // materialized crops have a tight row stride proportional only to width (40*4 = 160 bytes + alignment).
        XCTAssertLessThan(cropped.bytesPerRow, 512, "Cropped image should be backed by an independent tightly-sized buffer, not the full parent buffer")
        // Verify pixel content: x=580..599 was white (left half <600), x=600..619 was black (right half >=600).
        let leftPx = pixel(cropped, x: 5, y: 15)
        let rightPx = pixel(cropped, x: 35, y: 15)
        XCTAssertGreaterThan(leftPx.0, 220)
        XCTAssertLessThan(rightPx.0, 30)
    }

    func testMosaicPreservesVerticalOrientation() {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // CGContext bottom-left: y=0..32 is visual bottom (blue), y=32..64 is visual top (red)
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0, 0, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [1, 0, 0, 1])!)
        ctx.fill(CGRect(x: 0, y: 32, width: 64, height: 32))
        let base = ctx.makeImage()!

        let out = AnnotationRenderer.render(base: base, annotations: [
            .mosaic(rect: CGRect(x: 0, y: 0, width: 64, height: 64), blockSize: 16)
        ])
        let top = pixel(out, x: 32, y: 8)
        let bottom = pixel(out, x: 32, y: 56)
        XCTAssertGreaterThan(top.0, 200, "Mosaic top half should remain red, got \(top)")
        XCTAssertLessThan(top.2, 50)
        XCTAssertGreaterThan(bottom.2, 200, "Mosaic bottom half should remain blue, got \(bottom)")
        XCTAssertLessThan(bottom.0, 50)
    }

    func testDocumentUndoRedo() {
        var doc = AnnotationDocument()
        XCTAssertFalse(doc.canUndo)
        doc.add(.rect(CGRect(x: 1, y: 1, width: 5, height: 5), color: .red, lineWidth: 2))
        doc.add(.ellipse(CGRect(x: 1, y: 1, width: 5, height: 5), color: .red, lineWidth: 2))
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(doc.items.count, 1)
        XCTAssertTrue(doc.canRedo)
        XCTAssertTrue(doc.redo())
        XCTAssertEqual(doc.items.count, 2)
        doc.undo()
        doc.add(.text(string: "x", origin: .zero, color: .white, fontSize: 20))
        XCTAssertFalse(doc.canRedo)
    }

    func testRenderDoesNotFlipBase() {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0, 0, 0, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 50, width: 100, height: 50)) // top half white
        let base = ctx.makeImage()!
        let out = AnnotationRenderer.render(base: base, annotations: [.rect(CGRect(x: 2, y: 2, width: 10, height: 10), color: .red, lineWidth: 2)])
        let op = PixelBuffer(image: out)!
        XCTAssertGreaterThan(op.color(x: 50, y: 10).components![0], 0.9)
        XCTAssertLessThan(op.color(x: 50, y: 90).components![0], 0.1)
    }

    func testRenderPreservesDisplayP3ColorSpace() {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let base = makeImage(width: 60, height: 60, colorSpace: p3)
        let out = AnnotationRenderer.render(base: base, annotations: [.rect(CGRect(x: 5, y: 5, width: 30, height: 30), color: .blue, lineWidth: 4)])
        XCTAssertEqual(out.colorSpace?.name, CGColorSpace.displayP3)
    }

    func testRectRenderedRed() {
        XCTAssertEqual(RGBA.red.hexString, "#FA5151")
        let img = makeImage()
        let out = AnnotationRenderer.render(base: img, annotations: [.rect(CGRect(x: 10, y: 10, width: 50, height: 40), color: .red, lineWidth: 4)])
        let p = pixel(out, x: 20, y: 11)
        XCTAssertGreaterThan(p.0, 220)
        XCTAssertLessThan(p.1, 100)
        XCTAssertLessThan(p.2, 100)
    }

    func testTinyRectWithThickLineWidthStillRenders() {
        let img = makeImage(width: 80, height: 80)
        // 10x10 rect with 20px line width previously collapsed to CGRect.null via insetBy
        let out = AnnotationRenderer.render(base: img, annotations: [.rect(CGRect(x: 20, y: 20, width: 10, height: 10), color: .red, lineWidth: 20)])
        let p = pixel(out, x: 25, y: 25)
        XCTAssertGreaterThan(p.0, 220)
        XCTAssertLessThan(p.1, 100)
        XCTAssertLessThan(p.2, 100)
    }

    func testArrowAndPenRendered() {
        let img = makeImage(width: 120, height: 100)
        let out = AnnotationRenderer.render(base: img, annotations: [
            .arrow(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 90, y: 20), color: .blue, lineWidth: 4),
            .pen(points: [CGPoint(x: 10, y: 70), CGPoint(x: 50, y: 70), CGPoint(x: 90, y: 70)], color: .green, lineWidth: 4)
        ])
        let arrowPx = pixel(out, x: 50, y: 20)
        XCTAssertGreaterThan(arrowPx.2, 180)
        let penPx = pixel(out, x: 50, y: 70)
        XCTAssertGreaterThan(penPx.1, 150)
    }

    func testMosaicAveragesBoundaryAndCoversPriorAnnotations() {
        let img = makeImage() // left x<50 white, right x>=50 black
        // Draw a red rect across x=40..60, then mosaic over it across the white/black boundary
        let out = AnnotationRenderer.render(base: img, annotations: [
            .rect(CGRect(x: 42, y: 10, width: 16, height: 16), color: .red, lineWidth: 4),
            .mosaic(rect: CGRect(x: 34, y: 0, width: 32, height: 80), blockSize: 32)
        ])
        // Block x=34..66 spans both white and black, so box-averaged pixel must be mid-tone (neither pure 0 nor pure 255)
        let a = pixel(out, x: 36, y: 50)
        let b = pixel(out, x: 60, y: 50)
        XCTAssertEqual(a.0, b.0)
        XCTAssertGreaterThan(a.0, 50)
        XCTAssertLessThan(a.0, 200)
    }

    func testMosaicKeepsStrokeAnnotationsVisibleAboveRedaction() {
        let img = makeImage()
        let out = AnnotationRenderer.render(base: img, annotations: [
            .rect(CGRect(x: 20, y: 20, width: 40, height: 40), color: .red, lineWidth: 4),
            .ellipse(CGRect(x: 24, y: 24, width: 32, height: 32), color: .blue, lineWidth: 4),
            .pen(points: [CGPoint(x: 10, y: 70), CGPoint(x: 70, y: 70)], color: .green, lineWidth: 4),
            .mosaic(rect: CGRect(x: 0, y: 0, width: 80, height: 80), blockSize: 16)
        ])
        let rectPx = pixel(out, x: 20, y: 40)
        XCTAssertGreaterThan(rectPx.0, 200)
        XCTAssertLessThan(rectPx.1, 80)
        let ellipsePx = pixel(out, x: 40, y: 24)
        XCTAssertGreaterThan(ellipsePx.2, 180)
        let penPx = pixel(out, x: 40, y: 70)
        XCTAssertGreaterThan(penPx.1, 150)
    }

    func testTextAndMultilineRendered() {
        let img = makeImage(width: 220, height: 140)
        let out = AnnotationRenderer.render(base: img, annotations: [.text(string: "Hi\nThere", origin: CGPoint(x: 20, y: 20), color: .red, fontSize: 28)])
        let buf = PixelBuffer(image: out)!
        var topBandRed = false
        var lowerBandRed = false
        for y in 20..<55 {
            for x in 20..<180 {
                let c = buf.color(x: x, y: y).components!
                if c[0] > 0.7 && c[1] < 0.4 && c[2] < 0.4 { topBandRed = true }
            }
        }
        for y in 55..<110 {
            for x in 20..<180 {
                let c = buf.color(x: x, y: y).components!
                if c[0] > 0.7 && c[1] < 0.4 && c[2] < 0.4 { lowerBandRed = true }
            }
        }
        XCTAssertTrue(topBandRed, "First line of text should render in upper band")
        XCTAssertTrue(lowerBandRed, "Second line of text should render in lower band")
    }

    func testAnnotationDocumentTranslateAllShiftsActiveAndRedoStacks() {
        var doc = AnnotationDocument()
        doc.add(.rect(CGRect(x: 10, y: 20, width: 30, height: 40), color: .red, lineWidth: 2))
        doc.add(.arrow(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 25, y: 15), color: .blue, lineWidth: 4))
        doc.add(.text(string: "hi", origin: CGPoint(x: 12, y: 18), color: .green, fontSize: 18))
        XCTAssertTrue(doc.undo()) // move text to redo stack

        doc.translateAll(by: CGPoint(x: 20, y: -10))

        XCTAssertEqual(doc.items.count, 2)
        XCTAssertEqual(doc.items[0], .rect(CGRect(x: 30, y: 10, width: 30, height: 40), color: .red, lineWidth: 2))
        XCTAssertEqual(doc.items[1], .arrow(from: CGPoint(x: 25, y: -5), to: CGPoint(x: 45, y: 5), color: .blue, lineWidth: 4))

        XCTAssertTrue(doc.redo())
        XCTAssertEqual(doc.items[2], .text(string: "hi", origin: CGPoint(x: 32, y: 8), color: .green, fontSize: 18))
    }

    func testDocumentUpdateAndRemoveUndoRedo() {
        var doc = AnnotationDocument()
        let a1 = Annotation.arrow(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 80, y: 10), color: .red, lineWidth: 9)
        let a2 = Annotation.arrow(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 90, y: 40), color: .red, lineWidth: 9)
        doc.add(a1)
        XCTAssertTrue(doc.update(at: 0, with: a2))
        XCTAssertEqual(doc.items, [a2])
        // Updating with identical value is a no-op
        XCTAssertFalse(doc.update(at: 0, with: a2))

        XCTAssertTrue(doc.undo())
        XCTAssertEqual(doc.items, [a1])
        XCTAssertTrue(doc.redo())
        XCTAssertEqual(doc.items, [a2])

        XCTAssertTrue(doc.remove(at: 0))
        XCTAssertTrue(doc.items.isEmpty)
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(doc.items, [a2])
        XCTAssertTrue(doc.redo())
        XCTAssertTrue(doc.items.isEmpty)
    }

    func testTaperedArrowGeometryAndRendering() {
        let from = CGPoint(x: 20, y: 100)
        let to = CGPoint(x: 340, y: 100)
        let lw: CGFloat = 9
        let poly = AnnotationRenderer.arrowPolygon(from: from, to: to, lineWidth: lw)
        XCTAssertEqual(poly.count, 6)
        // poly = [from, neckLeft, barbLeft, to, barbRight, neckRight]
        XCTAssertEqual(poly[0].x, from.x, accuracy: 0.01)
        XCTAssertEqual(poly[3].x, to.x, accuracy: 0.01)

        let neckHalfW = abs(poly[1].y - from.y)
        let barbHalfW = abs(poly[2].y - from.y)
        XCTAssertGreaterThan(neckHalfW, 5)
        XCTAssertGreaterThan(barbHalfW, neckHalfW * 2.0, "Arrowhead barbs should flare noticeably wider than shaft neck")
        // Barbs are swept slightly behind neck (smaller x when pointing +x)
        XCTAssertLessThan(poly[2].x, poly[1].x, "Barbs should sweep slightly back behind neck")

        // Render and verify tapered width increases from tail to neck to arrowhead
        let img = makeImage(width: 380, height: 200)
        let out = AnnotationRenderer.render(base: img, annotations: [.arrow(from: from, to: to, color: .red, lineWidth: lw)])
        let buf = PixelBuffer(image: out)!

        func redVerticalSpan(atX x: Int) -> Int {
            var count = 0
            for y in 40..<160 {
                let c = buf.color(x: x, y: y).components!
                if c[0] > 0.7 && c[1] < 0.45 && c[2] < 0.45 { count += 1 }
            }
            return count
        }

        let nearTailSpan = redVerticalSpan(atX: 50)
        let midShaftSpan = redVerticalSpan(atX: 180)
        let nearNeckSpan = redVerticalSpan(atX: 280)
        let headSpan = redVerticalSpan(atX: Int(poly[1].x.rounded()) + 1)

        XCTAssertGreaterThan(nearTailSpan, 0)
        XCTAssertGreaterThan(midShaftSpan, nearTailSpan, "Shaft should taper wider from tail toward head")
        XCTAssertGreaterThan(nearNeckSpan, midShaftSpan, "Shaft should keep widening toward the neck")
        XCTAssertGreaterThan(headSpan, nearNeckSpan * 2, "Arrowhead should be substantially wider than the neck")
    }

    func testArrowHitTesting() {
        let from = CGPoint(x: 20, y: 80)
        let to = CGPoint(x: 220, y: 80)
        // Tail, middle shaft, and arrowhead barb should hit
        XCTAssertTrue(AnnotationRenderer.hitTestArrow(point: CGPoint(x: 22, y: 80), from: from, to: to, lineWidth: 9))
        XCTAssertTrue(AnnotationRenderer.hitTestArrow(point: CGPoint(x: 120, y: 83), from: from, to: to, lineWidth: 9))
        XCTAssertTrue(AnnotationRenderer.hitTestArrow(point: CGPoint(x: 185, y: 94), from: from, to: to, lineWidth: 9))
        // Far away point should miss
        XCTAssertFalse(AnnotationRenderer.hitTestArrow(point: CGPoint(x: 120, y: 130), from: from, to: to, lineWidth: 9))
        XCTAssertFalse(AnnotationRenderer.hitTestArrow(point: CGPoint(x: 5, y: 80), from: from, to: to, lineWidth: 9))
    }

    func testRectEllipsePenAndTextHitTesting() {
        // Rect: stroke hits, hollow interior misses, tiny rect interior hits
        let rect = CGRect(x: 40, y: 40, width: 120, height: 80)
        XCTAssertTrue(AnnotationRenderer.hitTestRect(point: CGPoint(x: 40, y: 80), rect: rect, lineWidth: 6, tolerance: 8))
        XCTAssertTrue(AnnotationRenderer.hitTestRect(point: CGPoint(x: 100, y: 42), rect: rect, lineWidth: 6, tolerance: 8))
        XCTAssertFalse(AnnotationRenderer.hitTestRect(point: CGPoint(x: 100, y: 80), rect: rect, lineWidth: 6, tolerance: 8))
        XCTAssertFalse(AnnotationRenderer.hitTestRect(point: CGPoint(x: 10, y: 10), rect: rect, lineWidth: 6, tolerance: 8))
        let tinyRect = CGRect(x: 10, y: 10, width: 14, height: 14)
        XCTAssertTrue(AnnotationRenderer.hitTestRect(point: CGPoint(x: 17, y: 17), rect: tinyRect, lineWidth: 4, tolerance: 8))

        // Ellipse: curve hits, hollow center misses, bounding-box corner misses
        let ellipse = CGRect(x: 50, y: 50, width: 120, height: 100)
        XCTAssertTrue(AnnotationRenderer.hitTestEllipse(point: CGPoint(x: 110, y: 52), rect: ellipse, lineWidth: 6, tolerance: 8))
        XCTAssertTrue(AnnotationRenderer.hitTestEllipse(point: CGPoint(x: 52, y: 100), rect: ellipse, lineWidth: 6, tolerance: 8))
        XCTAssertFalse(AnnotationRenderer.hitTestEllipse(point: CGPoint(x: 110, y: 100), rect: ellipse, lineWidth: 6, tolerance: 8))
        XCTAssertFalse(AnnotationRenderer.hitTestEllipse(point: CGPoint(x: 52, y: 52), rect: ellipse, lineWidth: 6, tolerance: 8))

        // Pen: on-segment hits, off-segment misses
        let penPoints = [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 20), CGPoint(x: 120, y: 70)]
        XCTAssertTrue(AnnotationRenderer.hitTestPen(point: CGPoint(x: 50, y: 24), points: penPoints, lineWidth: 6, tolerance: 8))
        XCTAssertTrue(AnnotationRenderer.hitTestPen(point: CGPoint(x: 100, y: 45), points: penPoints, lineWidth: 6, tolerance: 8))
        XCTAssertFalse(AnnotationRenderer.hitTestPen(point: CGPoint(x: 30, y: 80), points: penPoints, lineWidth: 6, tolerance: 8))

        // Text: inside text bounds hits, far away misses
        let textOrigin = CGPoint(x: 30, y: 40)
        let textBounds = AnnotationRenderer.textBoundingRect(string: "Hello World", origin: textOrigin, fontSize: 24)
        XCTAssertGreaterThan(textBounds.width, 40)
        XCTAssertGreaterThan(textBounds.height, 24)
        XCTAssertTrue(AnnotationRenderer.hitTestText(point: CGPoint(x: textBounds.midX, y: textBounds.midY), string: "Hello World", origin: textOrigin, fontSize: 24))
        XCTAssertFalse(AnnotationRenderer.hitTestText(point: CGPoint(x: 5, y: 5), string: "Hello World", origin: textOrigin, fontSize: 24))

        // Mosaic filled region is selectable
        let mosaic = Annotation.mosaic(rect: CGRect(x: 0, y: 0, width: 100, height: 100), blockSize: 16)
        XCTAssertTrue(mosaic.isEditable)
        XCTAssertTrue(AnnotationRenderer.hitTest(annotation: mosaic, at: CGPoint(x: 50, y: 50)))
        XCTAssertFalse(AnnotationRenderer.hitTest(annotation: mosaic, at: CGPoint(x: 140, y: 140)))

        // Clamped translation keeps bbox inside canvas and gracefully handles oversized boxes
        let canvas = CGRect(x: 0, y: 0, width: 200, height: 150)
        let clampedNormal = AnnotationRenderer.clampedTranslation(
            for: CGRect(x: 20, y: 20, width: 50, height: 40),
            rawDelta: CGPoint(x: 500, y: -100),
            in: canvas
        )
        XCTAssertEqual(clampedNormal, CGPoint(x: 130, y: -20))

        let clampedOversized = AnnotationRenderer.clampedTranslation(
            for: CGRect(x: -10, y: 10, width: 260, height: 40),
            rawDelta: CGPoint(x: 5, y: 10),
            in: canvas
        )
        XCTAssertEqual(clampedOversized, CGPoint(x: 5, y: 10))
    }

    func testStepBadgeDocumentAutoRenumberAndUndoRedo() {
        var doc = AnnotationDocument()
        XCTAssertEqual(doc.nextStepNumber, 1)

        doc.add(.step(number: doc.nextStepNumber, center: CGPoint(x: 30, y: 30), color: .red, diameter: 28))
        doc.add(.rect(CGRect(x: 10, y: 10, width: 40, height: 40), color: .blue, lineWidth: 4))
        doc.add(.step(number: doc.nextStepNumber, center: CGPoint(x: 80, y: 40), color: .red, diameter: 28))
        doc.add(.step(number: doc.nextStepNumber, center: CGPoint(x: 130, y: 50), color: .green, diameter: 36))
        XCTAssertEqual(doc.nextStepNumber, 4)

        // Delete middle step "2" (index 2) -> step "3" should auto-renumber to "2", rect untouched.
        XCTAssertTrue(doc.remove(at: 2))
        XCTAssertEqual(doc.nextStepNumber, 3)
        XCTAssertEqual(doc.items.count, 3)
        XCTAssertEqual(doc.items[0], .step(number: 1, center: CGPoint(x: 30, y: 30), color: .red, diameter: 28))
        XCTAssertEqual(doc.items[1], .rect(CGRect(x: 10, y: 10, width: 40, height: 40), color: .blue, lineWidth: 4))
        XCTAssertEqual(doc.items[2], .step(number: 2, center: CGPoint(x: 130, y: 50), color: .green, diameter: 36))

        // Undo restores exact pre-delete snapshot [1, rect, 2, 3].
        XCTAssertTrue(doc.undo())
        XCTAssertEqual(doc.nextStepNumber, 4)
        XCTAssertEqual(doc.items[2], .step(number: 2, center: CGPoint(x: 80, y: 40), color: .red, diameter: 28))
        XCTAssertEqual(doc.items[3], .step(number: 3, center: CGPoint(x: 130, y: 50), color: .green, diameter: 36))

        // Redo re-applies delete + renumber.
        XCTAssertTrue(doc.redo())
        XCTAssertEqual(doc.nextStepNumber, 3)
        XCTAssertEqual(doc.items[2], .step(number: 2, center: CGPoint(x: 130, y: 50), color: .green, diameter: 36))

        // Translate shifts step centers across active and redo stacks.
        doc.add(.step(number: doc.nextStepNumber, center: CGPoint(x: 160, y: 70), color: .yellow, diameter: 22))
        XCTAssertTrue(doc.undo())
        doc.translateAll(by: CGPoint(x: 10, y: -5))
        XCTAssertEqual(doc.items[0], .step(number: 1, center: CGPoint(x: 40, y: 25), color: .red, diameter: 28))
        XCTAssertTrue(doc.redo())
        XCTAssertEqual(doc.items[3], .step(number: 3, center: CGPoint(x: 170, y: 65), color: .yellow, diameter: 22))
    }

    func testStepBadgeRenderingContrastAndHitTesting() {
        let img = makeImage(width: 240, height: 120)
        let redCenter = CGPoint(x: 60, y: 60)
        let whiteCenter = CGPoint(x: 160, y: 60)
        let diameter: CGFloat = 56

        let out = AnnotationRenderer.render(base: img, annotations: [
            .step(number: 1, center: redCenter, color: .red, diameter: diameter),
            .step(number: 12, center: whiteCenter, color: .white, diameter: diameter)
        ])
        let buf = PixelBuffer(image: out)!

        // Red badge should contain both red circle fill and bright white digit pixels.
        var redFillCount = 0
        var whiteGlyphOnRedCount = 0
        for y in 36..<84 {
            for x in 36..<84 {
                let c = buf.color(x: x, y: y).components!
                if c[0] > 0.8 && c[1] < 0.45 && c[2] < 0.45 { redFillCount += 1 }
                if c[0] > 0.9 && c[1] > 0.9 && c[2] > 0.9 { whiteGlyphOnRedCount += 1 }
            }
        }
        XCTAssertGreaterThan(redFillCount, 400, "Red step badge should fill circle with red")
        XCTAssertGreaterThan(whiteGlyphOnRedCount, 40, "Red step badge should render bright white digit")

        // White badge (two-digit "12") should contain white fill and contrasting dark ink pixels.
        var whiteFillCount = 0
        var darkGlyphOnWhiteCount = 0
        for y in 36..<84 {
            for x in 136..<184 {
                let c = buf.color(x: x, y: y).components!
                if c[0] > 0.9 && c[1] > 0.9 && c[2] > 0.9 { whiteFillCount += 1 }
                if c[0] < 0.25 && c[1] < 0.25 && c[2] < 0.25 { darkGlyphOnWhiteCount += 1 }
            }
        }
        XCTAssertGreaterThan(whiteFillCount, 400, "White step badge should fill circle with white")
        XCTAssertGreaterThan(darkGlyphOnWhiteCount, 60, "White step badge should render dark contrasting digits")

        // Line width -> diameter mapping (Small / Medium / Large: 18 / 24 / 30 pt)
        XCTAssertEqual(AnnotationRenderer.stepDiameter(forLineWidthPixels: 4, scale: 2), 36)
        XCTAssertEqual(AnnotationRenderer.stepDiameter(forLineWidthPixels: 8, scale: 2), 48)
        XCTAssertEqual(AnnotationRenderer.stepDiameter(forLineWidthPixels: 12, scale: 2), 60)

        // Hit-testing & clamping
        let step = Annotation.step(number: 1, center: redCenter, color: .red, diameter: diameter)
        XCTAssertTrue(step.isEditable)
        XCTAssertTrue(AnnotationRenderer.hitTest(annotation: step, at: redCenter))
        XCTAssertTrue(AnnotationRenderer.hitTest(annotation: step, at: CGPoint(x: redCenter.x + 26, y: redCenter.y)))
        XCTAssertFalse(AnnotationRenderer.hitTest(annotation: step, at: CGPoint(x: redCenter.x + 45, y: redCenter.y)))

        let clamped = AnnotationRenderer.clampedStepCenter(CGPoint(x: 4, y: 118), diameter: 40, in: CGRect(x: 0, y: 0, width: 200, height: 120))
        XCTAssertEqual(clamped, CGPoint(x: 20, y: 100))
    }
}
