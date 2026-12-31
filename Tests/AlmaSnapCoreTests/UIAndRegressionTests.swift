import XCTest
import AppKit
import CoreGraphics
@testable import AlmaSnapCore

final class UIAndRegressionTests: XCTestCase {
    /// Make a 100x100 image whose TOP half (y=0..49 in top-left coords) is RED and BOTTOM half is BLUE.
    private func makeTopRedBottomBlueImage(width: Int = 100, height: Int = 100) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // CGContext bottom-left: y=0..h/2 is visual bottom (BLUE), y=h/2..h is visual top (RED)
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0, 0, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [1, 0, 0, 1])!)
        ctx.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        return ctx.makeImage()!
    }

    func testPinImageViewDrawsUpright() {
        let img = makeTopRedBottomBlueImage(width: 80, height: 80)
        let view = PinImageView(frame: NSRect(x: 0, y: 0, width: 80, height: 80))
        view.image = img

        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return XCTFail("Failed to allocate bitmap rep")
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let rendered = rep.cgImage, let buf = PixelBuffer(image: rendered) else {
            return XCTFail("Failed to capture PinImageView render")
        }
        // In top-left PixelBuffer coordinates, top quarter must be RED, bottom quarter must be BLUE (scale-independent)
        let cx = rendered.width / 2
        let top = buf.color(x: cx, y: rendered.height / 4).components!
        let bottom = buf.color(x: cx, y: rendered.height * 3 / 4).components!
        XCTAssertGreaterThan(top[0], 0.8, "PinImageView top should be red, got \(top)")
        XCTAssertLessThan(top[2], 0.2, "PinImageView top should not be blue, got \(top)")
        XCTAssertGreaterThan(bottom[2], 0.8, "PinImageView bottom should be blue, got \(bottom)")
        XCTAssertLessThan(bottom[0], 0.2, "PinImageView bottom should not be red, got \(bottom)")
    }

    func testMagnifierDrawsUpright() {
        let img = makeTopRedBottomBlueImage(width: 200, height: 200)
        let display = DisplayInfo(displayID: 1,
                                  frameCG: CGRect(x: 0, y: 0, width: 200, height: 200),
                                  pixelWidth: 200, pixelHeight: 200, scale: 1, image: img)
        let view = OverlayView(display: display)
        // Draw magnifier centered right on the red/blue boundary (y=100) into a flipped bitmap context
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: 200)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        view.drawMagnifier(at: CGPoint(x: 50, y: 100), in: ctx)
        NSGraphicsContext.restoreGraphicsState()

        guard let out = ctx.makeImage(), let buf = PixelBuffer(image: out) else {
            return XCTFail("Failed to render magnifier")
        }
        // Magnifier box is placed to the right of (50,100) around x=72..182, y=78..188? Let's compute exact box:
        // origin.x = 50 + 22 = 72; origin.y = 100 + 22 = 122, 122+110+24=256 > 196 -> flipped above: 100 - 22 - 110 = -32 -> clamped to 4
        // So box is (72, 4, 110, 110), midY = 59. Top inside box (y=25) should be RED, bottom inside box (y=90) should be BLUE.
        let magTop = buf.color(x: 100, y: 25).components!
        let magBottom = buf.color(x: 100, y: 90).components!
        XCTAssertGreaterThan(magTop[0], 0.8, "Magnifier top should be red (upright), got \(magTop)")
        XCTAssertGreaterThan(magBottom[2], 0.8, "Magnifier bottom should be blue (upright), got \(magBottom)")
    }

    func testMagnifierFollowsCrosshairBeforeSelectionLocked() {
        let img = makeTopRedBottomBlueImage(width: 200, height: 200)
        let display = DisplayInfo(displayID: 1,
                                  frameCG: CGRect(x: 0, y: 0, width: 200, height: 200),
                                  pixelWidth: 200, pixelHeight: 200, scale: 1, image: img)
        let view = OverlayView(display: display)
        XCTAssertFalse(view.shouldShowMagnifier)

        view.armHoverAfterPointerMotion(from: CGPoint(x: 40, y: 40))
        XCTAssertTrue(view.shouldShowMagnifier)
        XCTAssertNil(view.hoveredWindowRect)

        view.handleMouseMoved(to: CGPoint(x: 40, y: 40))
        XCTAssertTrue(view.shouldShowMagnifier)
        XCTAssertFalse(view.isLocked)
        XCTAssertEqual(view.copyColorShortcutHint(), "s 复制")
        view.copyColorHotKey = nil
        XCTAssertNil(view.copyColorShortcutHint())
        view.copyColorHotKey = .defaultCopyColor

        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return XCTFail("Failed to cache overlay display")
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let cached = rep.cgImage, let buf = PixelBuffer(image: cached) else {
            return XCTFail("Failed to read cached overlay pixels")
        }
        // Magnifier sits to the lower-right of (40,40): origin ≈ (62,62), size 110.
        let mag = buf.color(x: 90, y: 90).components!
        XCTAssertGreaterThan(mag[0] + mag[1] + mag[2], 0.4, "Crosshair magnifier should paint an opaque loupe, got \(mag)")
    }

    func testToolbarPlacementPrefersBelowThenAboveThenInside() {
        let bounds = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let tbSize = CGSize(width: 668, height: 44)

        // Room below -> place below selection
        let below = OverlayController.toolbarOrigin(for: CGRect(x: 100, y: 100, width: 300, height: 200),
                                                    toolbarSize: tbSize, in: bounds)
        XCTAssertEqual(below.y, 310)

        // Touching bottom edge, room above -> place ABOVE selection (not inside!)
        let above = OverlayController.toolbarOrigin(for: CGRect(x: 100, y: 550, width: 300, height: 240),
                                                    toolbarSize: tbSize, in: bounds)
        XCTAssertEqual(above.y, 550 - 44 - 10)

        // Full-height selection -> fallback inside bottom
        let inside = OverlayController.toolbarOrigin(for: CGRect(x: 100, y: 10, width: 300, height: 780),
                                                     toolbarSize: tbSize, in: bounds)
        XCTAssertGreaterThanOrEqual(inside.y, 4)
        XCTAssertLessThanOrEqual(inside.y + tbSize.height, bounds.height - 4)

        // Narrow screen narrower than toolbar -> never negative X
        let narrow = OverlayController.toolbarOrigin(for: CGRect(x: 50, y: 100, width: 200, height: 100),
                                                     toolbarSize: tbSize, in: CGRect(x: 0, y: 0, width: 500, height: 800))
        XCTAssertGreaterThanOrEqual(narrow.x, 4)
    }

    func testOCRResultWindowUpdatesCopyableText() {
        _ = NSApplication.shared
        let wc = OCRResultWindowController.showLoading(text: "识别中…")
        defer { wc.close() }
        XCTAssertEqual(wc.currentTextForCopy, "")

        wc.update(text: "识别出的真实文本")
        XCTAssertEqual(wc.currentTextForCopy, "识别出的真实文本")

        wc.showError("模拟错误")
        XCTAssertEqual(wc.currentTextForCopy, "")
    }

    func testOCRCompactParagraphsPreservesManualEdits() {
        _ = NSApplication.shared
        let original = "第一行\n第二行\n\nHello\nWorld"
        let wc = OCRResultWindowController.show(text: original)
        defer { wc.close() }

        // 1. Without edits, merging and restoring returns the original line breaks exactly.
        wc.toggleCompactParagraphsForTesting()
        XCTAssertTrue(wc.isCompactParagraphsForTesting)
        XCTAssertEqual(wc.currentTextForCopy, "第一行第二行\n\nHello World")
        wc.toggleCompactParagraphsForTesting()
        XCTAssertFalse(wc.isCompactParagraphsForTesting)
        XCTAssertEqual(wc.currentTextForCopy, original)

        // 2. Edits in uncompacted mode feed the merge and are restored losslessly.
        let editedUncompacted = "已编辑第一行\n已编辑第二行"
        wc.setTextForTesting(editedUncompacted)
        wc.toggleCompactParagraphsForTesting()
        XCTAssertTrue(wc.isCompactParagraphsForTesting)
        XCTAssertEqual(wc.currentTextForCopy, "已编辑第一行已编辑第二行")
        wc.toggleCompactParagraphsForTesting()
        XCTAssertFalse(wc.isCompactParagraphsForTesting)
        XCTAssertEqual(wc.currentTextForCopy, editedUncompacted)

        // 3. Edits made while compacted are never overwritten when restoring line breaks.
        wc.toggleCompactParagraphsForTesting()
        XCTAssertEqual(wc.currentTextForCopy, "已编辑第一行已编辑第二行")
        let editedWhileCompact = "合并态下再次编辑"
        wc.setTextForTesting(editedWhileCompact)
        wc.toggleCompactParagraphsForTesting()
        XCTAssertFalse(wc.isCompactParagraphsForTesting)
        XCTAssertEqual(wc.currentTextForCopy, editedWhileCompact)
    }

    @MainActor
    func testOCRCompactParagraphsFlushesRealNSTextViewAndIMEMarkedText() throws {
        _ = NSApplication.shared
        let wc = OCRResultWindowController.show(text: "第一行公圆\n第二行")
        defer { wc.close() }
        wc.window?.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))

        guard let tv = wc.findTextViewForTesting() else {
            throw XCTSkip("SwiftUI TextEditor did not materialize an NSTextView in this environment")
        }
        wc.window?.makeFirstResponder(tv)

        // Replace "圆" -> "园" using real NSTextView editing APIs.
        tv.setSelectedRange(NSRange(location: 4, length: 1))
        tv.deleteBackward(nil)
        tv.insertText("园", replacementRange: NSRange(location: NSNotFound, length: 0))
        // Add uncommitted IME marked text at the end (e.g. Chinese Pinyin before pressing Space/Enter).
        tv.setMarkedText(
            "散步",
            selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: (tv.string as NSString).length, length: 0)
        )
        XCTAssertTrue(tv.hasMarkedText())

        wc.toggleCompactParagraphsForTesting()
        XCTAssertTrue(wc.isCompactParagraphsForTesting)
        XCTAssertFalse(tv.hasMarkedText(), "Merging paragraphs must commit active IME marked text")
        XCTAssertEqual(wc.currentTextForCopy, "第一行公园第二行散步")

        wc.toggleCompactParagraphsForTesting()
        XCTAssertFalse(wc.isCompactParagraphsForTesting)
        XCTAssertEqual(wc.currentTextForCopy, "第一行公园\n第二行散步")
    }

    @MainActor
    func testOverlayEnterCopyClosesPanelsAndGlobalEscapeExits() {
        _ = NSApplication.shared
        let controller = OverlayController.shared
        controller.cancel()
        defer {
            controller.onFinish = nil
            controller.cancel()
        }

        let img = makeTopRedBottomBlueImage(width: 400, height: 300)
        let display = DisplayInfo(
            displayID: 1,
            frameCG: CGRect(x: 0, y: 0, width: 400, height: 300),
            pixelWidth: 400,
            pixelHeight: 300,
            scale: 1,
            image: img
        )
        var finishCount = 0
        controller.onFinish = { finishCount += 1 }
        controller.present(displays: [display])

        XCTAssertEqual(controller.state, .selecting)
        XCTAssertEqual(controller.currentPanels.count, 1)
        let firstPanel = controller.currentPanels[0]
        XCTAssertFalse(firstPanel.isOpaque, "OverlayPanel must be non-opaque so detaching contentView cannot flash black")

        // Lock selection via drag and press Enter -> must copy and dismiss panel completely.
        guard let view = controller.currentActiveView else {
            XCTFail("Expected active OverlayView")
            return
        }
        view.handleMouseDown(at: CGPoint(x: 40, y: 40))
        view.handleMouseDragged(to: CGPoint(x: 200, y: 160))
        view.handleMouseUp(at: CGPoint(x: 200, y: 160))
        XCTAssertEqual(controller.state, .locked)

        let enterEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: 36
        )!
        XCTAssertTrue(controller.handleKey(enterEvent))
        XCTAssertEqual(controller.state, .idle)
        XCTAssertTrue(controller.currentPanels.isEmpty)
        XCTAssertFalse(firstPanel.isVisible)
        XCTAssertEqual(firstPanel.alphaValue, 0, accuracy: 0.001)
        XCTAssertEqual(finishCount, 1)

        // Present again and verify global Esc fallback cancels even when overlay is not frontmost.
        controller.present(displays: [display])
        let secondPanel = controller.currentPanels[0]
        XCTAssertFalse(controller.handleGlobalEscapeIfNeeded(keyCode: 36))
        XCTAssertEqual(controller.state, .selecting)
        XCTAssertTrue(controller.handleGlobalEscapeIfNeeded(keyCode: 53))
        XCTAssertEqual(controller.state, .idle)
        XCTAssertTrue(controller.currentPanels.isEmpty)
        XCTAssertFalse(secondPanel.isVisible)
        XCTAssertEqual(finishCount, 2)
    }

    func testOCRResultWindowSplitViewWithImageAndLines() {
        _ = NSApplication.shared
        let img = makeTopRedBottomBlueImage(width: 200, height: 120)
        let wc = OCRResultWindowController.showLoading(text: "识别中…", image: img)
        defer { wc.close() }

        XCTAssertTrue(wc.hasImage)
        if let frame = wc.window?.frame,
           let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main ?? NSScreen.screens.first {
            XCTAssertGreaterThanOrEqual(frame.width, min(1120, screen.visibleFrame.width - 48))
            XCTAssertGreaterThanOrEqual(frame.height, min(720, screen.visibleFrame.height - 48))
            XCTAssertLessThanOrEqual(abs(frame.midX - screen.visibleFrame.midX), 2.0)
            XCTAssertLessThanOrEqual(abs(frame.midY - screen.visibleFrame.midY), 2.0)
        } else {
            XCTFail("Expected OCR window frame to exist")
        }

        let lines = [
            OCRLine(text: "第一行文字", boundingBox: CGRect(x: 0.1, y: 0.6, width: 0.5, height: 0.2)),
            OCRLine(text: "第二行文字", boundingBox: CGRect(x: 0.1, y: 0.3, width: 0.5, height: 0.2))
        ]
        wc.update(lines: lines)
        XCTAssertEqual(wc.recognizedLines, lines)
        XCTAssertEqual(wc.currentTextForCopy, "第一行文字\n第二行文字")

        XCTAssertEqual(
            OCRResultWindowController.mergeParagraphLines("中文第一行\n中文第二行\n\nHello\nWorld"),
            "中文第一行中文第二行\n\nHello World"
        )
    }

    func testToolbarWidthMatchesEstimatedWidth() {
        let tb = ToolbarView(width: ToolbarView.estimatedWidth())
        XCTAssertEqual(tb.frame.width, ToolbarView.estimatedWidth())
    }

    func testToolbarPlacesCancelAfterOCRAndConfirmCheckmarkLast() {
        let tb = ToolbarView(width: ToolbarView.estimatedWidth())
        let buttons = tb.subviews.compactMap { $0 as? NSButton }.filter { $0.toolTip != nil }
        let tips = buttons.sorted { $0.frame.minX < $1.frame.minX }.compactMap(\.toolTip)
        guard let ocrIndex = tips.firstIndex(of: "提取文字 I"),
              let cancelIndex = tips.firstIndex(of: "取消 Esc"),
              let confirmIndex = tips.firstIndex(of: "完成并复制 Enter") else {
            return XCTFail("Toolbar is missing OCR, cancel, or confirm buttons: \(tips)")
        }
        XCTAssertEqual(cancelIndex, ocrIndex + 1)
        XCTAssertEqual(confirmIndex, cancelIndex + 1)
        XCTAssertEqual(confirmIndex, tips.count - 1)
        let confirm = buttons.first { $0.toolTip == "完成并复制 Enter" }
        XCTAssertEqual(confirm?.contentTintColor, .white)
        XCTAssertFalse(tips.contains("复制 ⌘C / Enter"), "Copy icon duplicates the confirm checkmark and should be removed")
        XCTAssertTrue(tips.contains("形状 (R / O / P)"))
        XCTAssertTrue(tips.contains(where: { $0.hasPrefix("颜色") }))
        XCTAssertFalse(tips.contains(where: { $0.hasPrefix("线宽") }))
        XCTAssertFalse(tips.contains("矩形 (R)"))
        XCTAssertFalse(tips.contains("椭圆 (O)"))
        XCTAssertFalse(tips.contains("画笔 (P)"))
    }

    func testShapeToolDefaultsToRectAndRemembersLastSwitch() {
        let suite = "AlmaSnapTests.ShapeTool.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(ToolbarView.loadLastShapeTool(defaults: defaults), .rect)
        ToolbarView.saveLastShapeTool(.pen, defaults: defaults)
        XCTAssertEqual(ToolbarView.loadLastShapeTool(defaults: defaults), .pen)
        ToolbarView.saveLastShapeTool(.ellipse, defaults: defaults)
        XCTAssertEqual(ToolbarView.loadLastShapeTool(defaults: defaults), .ellipse)
        ToolbarView.saveLastShapeTool(.arrow, defaults: defaults)
        XCTAssertEqual(ToolbarView.loadLastShapeTool(defaults: defaults), .ellipse)
    }

    func testOverlaySelectionSupportsResizeMoveWidenedBorderAndAnnotationShift() {
        let img = makeTopRedBottomBlueImage(width: 400, height: 400)
        let display = DisplayInfo(
            displayID: 1,
            frameCG: CGRect(x: 0, y: 0, width: 400, height: 400),
            pixelWidth: 400,
            pixelHeight: 400,
            scale: 1,
            image: img
        )
        let view = OverlayView(display: display)

        // Widened selection border requirement (>= 3pt)
        XCTAssertGreaterThanOrEqual(OverlayView.selectionBorderWidth, 3.0)
        XCTAssertNil(view.currentTool, "Locked selection should default to selection adjustment mode")

        var lockedRect: CGRect?
        var changedEvents: [(CGRect, CGPoint)] = []
        var copyCount = 0
        var addedAnnotations: [Annotation] = []
        view.onSelectionLocked = { lockedRect = $0 }
        view.onSelectionChanged = { rect, delta in changedEvents.append((rect, delta)) }
        view.onCopy = { copyCount += 1 }
        view.onAnnotationAdded = { addedAnnotations.append($0) }

        // 1. Initial selection drag (50, 60) -> (150, 160)
        view.handleMouseDown(at: CGPoint(x: 50, y: 60))
        view.handleMouseDragged(to: CGPoint(x: 150, y: 160))
        view.handleMouseUp(at: CGPoint(x: 150, y: 160))
        XCTAssertTrue(view.isLocked)
        XCTAssertEqual(lockedRect, CGRect(x: 50, y: 60, width: 100, height: 100))
        XCTAssertEqual(view.croppedBase?.width, 100)
        XCTAssertEqual(view.croppedBase?.height, 100)

        // 2. Drag right border outward by +40pt -> width becomes 140
        view.handleMouseDown(at: CGPoint(x: 152, y: 110))
        view.handleMouseDragged(to: CGPoint(x: 192, y: 110))
        view.handleMouseUp(at: CGPoint(x: 192, y: 110))
        XCTAssertEqual(view.lockedSelection, CGRect(x: 50, y: 60, width: 140, height: 100))
        XCTAssertEqual(view.croppedBase?.width, 140)
        XCTAssertEqual(changedEvents.last?.1, .zero)

        // 3. Drag top-left corner by (-20, -10) -> origin shifts, annotation delta should be (+20, +10)
        view.handleMouseDown(at: CGPoint(x: 50, y: 60))
        view.handleMouseDragged(to: CGPoint(x: 30, y: 50))
        view.handleMouseUp(at: CGPoint(x: 30, y: 50))
        XCTAssertEqual(view.lockedSelection, CGRect(x: 30, y: 50, width: 160, height: 110))
        XCTAssertEqual(view.croppedBase?.width, 160)
        XCTAssertEqual(view.croppedBase?.height, 110)
        XCTAssertEqual(changedEvents.last?.1, CGPoint(x: 20, y: 10))

        // 4. Drag inside selection (with no annotation tool active) -> moves selection preserving exact size
        view.handleMouseDown(at: CGPoint(x: 100, y: 100))
        view.handleMouseDragged(to: CGPoint(x: 160, y: 140))
        view.handleMouseUp(at: CGPoint(x: 160, y: 140))
        XCTAssertEqual(view.lockedSelection, CGRect(x: 90, y: 90, width: 160, height: 110))
        XCTAssertEqual(view.croppedBase?.width, 160)
        XCTAssertEqual(view.croppedBase?.height, 110)
        XCTAssertEqual(changedEvents.last?.1, CGPoint(x: -60, y: -40))

        // 5. Clicking outside selection does not accidentally close/copy
        view.handleMouseDown(at: CGPoint(x: 10, y: 10))
        view.handleMouseUp(at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(copyCount, 0)

        // 6. When an annotation tool is selected, dragging interior annotates, while dragging border still resizes
        view.currentTool = .rect
        view.handleMouseDown(at: CGPoint(x: 110, y: 110))
        view.handleMouseDragged(to: CGPoint(x: 160, y: 150))
        view.handleMouseUp(at: CGPoint(x: 160, y: 150))
        XCTAssertEqual(addedAnnotations.count, 1)
        XCTAssertEqual(view.lockedSelection, CGRect(x: 90, y: 90, width: 160, height: 110))

        view.handleMouseDown(at: CGPoint(x: 252, y: 145))
        view.handleMouseDragged(to: CGPoint(x: 272, y: 145))
        view.handleMouseUp(at: CGPoint(x: 272, y: 145))
        XCTAssertEqual(view.lockedSelection, CGRect(x: 90, y: 90, width: 180, height: 110))

        // 7. Double-clicking inside selection still copies
        view.handleMouseDown(at: CGPoint(x: 140, y: 140), clickCount: 2)
        XCTAssertEqual(copyCount, 1)
    }

    func testOverlayDrawsWidenedBlueSelectionBorder() {
        let img = makeTopRedBottomBlueImage(width: 200, height: 200)
        let display = DisplayInfo(
            displayID: 1,
            frameCG: CGRect(x: 0, y: 0, width: 200, height: 200),
            pixelWidth: 200,
            pixelHeight: 200,
            scale: 1,
            image: img
        )
        let view = OverlayView(display: display)
        view.handleMouseDown(at: CGPoint(x: 40, y: 20))
        view.handleMouseDragged(to: CGPoint(x: 160, y: 80))
        view.handleMouseUp(at: CGPoint(x: 160, y: 80))

        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return XCTFail("Failed to allocate bitmap rep")
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let rendered = rep.cgImage, let buf = PixelBuffer(image: rendered) else {
            return XCTFail("Failed to render OverlayView")
        }
        let scaleX = CGFloat(rendered.width) / view.bounds.width
        let scaleY = CGFloat(rendered.height) / view.bounds.height

        // Top border sits outside y=20 across y in [17, 20) (3pt wide).
        // Sample near x=70 (away from corner and mid-top handle) at y=18 (2pt outside selection edge).
        let borderPx = buf.color(x: Int(70 * scaleX), y: Int(18 * scaleY)).components!
        XCTAssertGreaterThan(borderPx[2], 0.75, "Widened border at 2pt outside selection should be blue, got \(borderPx)")
        XCTAssertLessThan(borderPx[0], 0.3, "Widened border should not be red background, got \(borderPx)")
    }

    func testDefaultLineWidthCycleUsesMediumDefault() {
        XCTAssertEqual(OverlayController.defaultLineWidthCycle, [2, 4, 6])
        XCTAssertEqual(OverlayController.defaultLineWidthIndex, 1)
        XCTAssertEqual(OverlayController.defaultLineWidthCycle[OverlayController.defaultLineWidthIndex], 4)
    }

    func testArrowEndpointDraggingAndBodyMoving() {
        _ = NSApplication.shared
        let img = makeTopRedBottomBlueImage(width: 400, height: 300)
        let display = DisplayInfo(displayID: 1,
                                  frameCG: CGRect(x: 0, y: 0, width: 400, height: 300),
                                  pixelWidth: 400, pixelHeight: 300, scale: 1, image: img)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let view = OverlayView(display: display)
        window.contentView = view

        var doc = AnnotationDocument()
        var copyCalled = false
        view.onAnnotationAdded = { ann in
            doc.add(ann)
            view.annotations = doc.items
        }
        view.onAnnotationUpdated = { idx, ann in
            doc.update(at: idx, with: ann)
            view.annotations = doc.items
        }
        view.onAnnotationRemoved = { idx in
            doc.remove(at: idx)
            view.annotations = doc.items
        }
        view.onCopy = { copyCalled = true }

        func event(_ type: NSEvent.EventType, at viewPoint: CGPoint, clickCount: Int = 1) -> NSEvent {
            let winPt = view.convert(viewPoint, to: nil)
            return NSEvent.mouseEvent(with: type, location: winPt, modifierFlags: [],
                                      timestamp: 0, windowNumber: window.windowNumber,
                                      context: nil, eventNumber: 1, clickCount: clickCount, pressure: 1)!
        }

        // 1. Drag to lock selection (50, 50) -> (350, 250)
        view.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 50, y: 50)))
        view.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: 350, y: 250)))
        view.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 350, y: 250)))
        XCTAssertTrue(view.isLocked)

        // 2. Select arrow tool and draw an arrow from (100, 120) to (260, 120) in view coords
        //    In selection pixels (sel origin = 50, 50, scale = 1): from=(50, 70), to=(210, 70)
        view.currentTool = .arrow
        view.currentLineWidth = 9
        view.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 100, y: 120)))
        view.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: 260, y: 120)))
        view.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 260, y: 120)))

        XCTAssertEqual(doc.items.count, 1)
        XCTAssertEqual(view.selectedArrowIndex, 0, "Newly created arrow should be auto-selected for immediate adjustment")
        guard case let .arrow(f0, t0, _, _) = doc.items[0] else {
            return XCTFail("Expected arrow annotation")
        }
        XCTAssertEqual(f0.x, 50, accuracy: 1)
        XCTAssertEqual(f0.y, 70, accuracy: 1)
        XCTAssertEqual(t0.x, 210, accuracy: 1)
        XCTAssertEqual(t0.y, 70, accuracy: 1)

        // 3. Drag the tip (end) handle from (260, 120) to (300, 170) -> pixel (250, 120)
        view.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 260, y: 120)))
        view.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: 300, y: 170)))
        view.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 300, y: 170)))

        guard case let .arrow(f1, t1, _, _) = doc.items[0] else {
            return XCTFail("Expected updated arrow after tip drag")
        }
        XCTAssertEqual(f1.x, 50, accuracy: 1, "Tail should stay fixed while dragging tip")
        XCTAssertEqual(f1.y, 70, accuracy: 1)
        XCTAssertEqual(t1.x, 250, accuracy: 1, "Tip should move to new drag location")
        XCTAssertEqual(t1.y, 120, accuracy: 1)
        XCTAssertEqual(view.selectedArrowIndex, 0)

        // 4. Drag the tail (start) handle from (100, 120) to (50, 80) (right onto selection edge!) -> pixel (0, 30)
        view.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 100, y: 120)))
        view.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: 50, y: 80)))
        view.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 50, y: 80)))

        guard case let .arrow(f2, t2, _, _) = doc.items[0] else {
            return XCTFail("Expected updated arrow after tail drag")
        }
        XCTAssertEqual(f2.x, 0, accuracy: 1, "Tail should move to new drag location")
        XCTAssertEqual(f2.y, 30, accuracy: 1)
        XCTAssertEqual(t2.x, 250, accuracy: 1, "Tip should stay fixed while dragging tail")
        XCTAssertEqual(t2.y, 120, accuracy: 1)

        // 5. Clicking the edge handle slightly outside lockedSelection (x=46, y=80) must NOT trigger copy!
        view.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 46, y: 80)))
        view.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: 80, y: 100)))
        view.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 80, y: 100)))
        XCTAssertFalse(copyCalled, "Grabbing an edge handle should drag the handle rather than copying")
        guard case let .arrow(f3, _, _, _) = doc.items[0] else {
            return XCTFail("Expected updated arrow after edge handle drag")
        }
        XCTAssertEqual(f3.x, 30, accuracy: 1)
        XCTAssertEqual(f3.y, 50, accuracy: 1)

        // 6. Drag the arrow body near its midpoint: view midpoint ≈ ((80+300)/2, (100+170)/2) = (190, 135)
        //    Move by (+20, +10)
        view.mouseDown(with: event(.leftMouseDown, at: CGPoint(x: 190, y: 135)))
        view.mouseDragged(with: event(.leftMouseDragged, at: CGPoint(x: 210, y: 145)))
        view.mouseUp(with: event(.leftMouseUp, at: CGPoint(x: 210, y: 145)))
        guard case let .arrow(f4, t4, _, _) = doc.items[0] else {
            return XCTFail("Expected moved arrow")
        }
        XCTAssertEqual(f4.x, 50, accuracy: 1)
        XCTAssertEqual(f4.y, 60, accuracy: 1)
        XCTAssertEqual(t4.x, 270, accuracy: 1)
        XCTAssertEqual(t4.y, 130, accuracy: 1)

        // 7. Switching away from arrow tool hides selection handles
        view.currentTool = .pen
        XCTAssertNil(view.selectedArrowIndex)
    }

    func testTextEditingMovingAndDeleting() {
        _ = NSApplication.shared
        let img = makeTopRedBottomBlueImage(width: 400, height: 300)
        let display = DisplayInfo(displayID: 1,
                                  frameCG: CGRect(x: 0, y: 0, width: 400, height: 300),
                                  pixelWidth: 400, pixelHeight: 300, scale: 1, image: img)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let view = OverlayView(display: display)
        window.contentView = view

        var doc = AnnotationDocument()
        var copyCount = 0
        view.onAnnotationAdded = { ann in
            doc.add(ann)
            view.annotations = doc.items
        }
        view.onAnnotationUpdated = { idx, ann in
            doc.update(at: idx, with: ann)
            view.annotations = doc.items
        }
        view.onAnnotationRemoved = { idx in
            doc.remove(at: idx)
            view.annotations = doc.items
        }
        view.onCopy = { copyCount += 1 }

        // Lock selection (50, 50) -> (350, 250)
        view.handleMouseDown(at: CGPoint(x: 50, y: 50))
        view.handleMouseDragged(to: CGPoint(x: 350, y: 250))
        view.handleMouseUp(at: CGPoint(x: 350, y: 250))
        XCTAssertTrue(view.isLocked)

        // 1. Create text annotation in blue
        view.currentTool = .text
        view.currentColor = .blue
        view.handleMouseDown(at: CGPoint(x: 100, y: 100))
        XCTAssertTrue(view.isTextEditing)
        XCTAssertEqual(view.textField?.drawsBackground, false)
        XCTAssertEqual(view.textField?.isBordered, false)
        XCTAssertNil(view.textField?.placeholderString)
        XCTAssertEqual(view.textField?.layer?.borderWidth ?? 0, 0)
        view.textField?.stringValue = "Hello"
        // Clicking elsewhere while editing commits the current text and starts the next input immediately.
        view.handleMouseDown(at: CGPoint(x: 180, y: 140))
        XCTAssertEqual(doc.items.count, 1)
        XCTAssertTrue(view.isTextEditing, "The same click should open the next text input")
        view.cancelTextInput()

        XCTAssertEqual(doc.items.count, 1)
        XCTAssertEqual(view.selectedAnnotationIndex, 0)
        guard case let .text(s0, o0, c0, fs0) = doc.items[0] else {
            return XCTFail("Expected text annotation")
        }
        XCTAssertEqual(s0, "Hello")
        XCTAssertEqual(c0, .blue)

        // 2. Drag text to move by (+40, +30)
        let textRect0 = AnnotationRenderer.textBoundingRect(string: s0, origin: o0, fontSize: fs0)
        let startViewPt = CGPoint(x: 50 + textRect0.midX, y: 50 + textRect0.midY)
        let endViewPt = CGPoint(x: startViewPt.x + 40, y: startViewPt.y + 30)
        view.handleMouseDown(at: startViewPt)
        view.handleMouseDragged(to: endViewPt)
        view.handleMouseUp(at: endViewPt)

        guard case let .text(s1, o1, c1, _) = doc.items[0] else {
            return XCTFail("Expected moved text annotation")
        }
        XCTAssertEqual(s1, "Hello")
        XCTAssertEqual(o1.x, o0.x + 40, accuracy: 1)
        XCTAssertEqual(o1.y, o0.y + 30, accuracy: 1)
        XCTAssertEqual(c1, .blue)

        // 3. Double-click text while using a different color/tool -> enters inline edit, does NOT copy, preserves blue color
        view.currentTool = nil
        view.currentColor = .red
        let movedCenter = CGPoint(x: 50 + o1.x + textRect0.width / 2, y: 50 + o1.y + textRect0.height / 2)
        view.handleMouseDown(at: movedCenter, clickCount: 2)
        XCTAssertEqual(copyCount, 0, "Double-clicking text must edit it instead of copying")
        XCTAssertTrue(view.isTextEditing)
        XCTAssertEqual(view.textField?.stringValue, "Hello")

        view.textField?.stringValue = "Updated Text"
        view.commitInlineTextIfNeeded()
        guard case let .text(s2, o2, c2, _) = doc.items[0] else {
            return XCTFail("Expected edited text annotation")
        }
        XCTAssertEqual(s2, "Updated Text")
        XCTAssertEqual(o2.x, o1.x, accuracy: 0.5)
        XCTAssertEqual(o2.y, o1.y, accuracy: 0.5)
        XCTAssertEqual(c2, .blue, "Editing existing text without picking a new color should preserve its original color")

        // 4. Undo restores previous text
        XCTAssertTrue(doc.undo())
        view.annotations = doc.items
        if case let .text(sUndo, _, _, _) = doc.items[0] {
            XCTAssertEqual(sUndo, "Hello")
        } else {
            XCTFail("Expected text after undo")
        }
        XCTAssertTrue(doc.redo())
        view.annotations = doc.items

        // 5. Clicking empty space twice still copies
        view.handleMouseDown(at: CGPoint(x: 320, y: 220), clickCount: 2)
        XCTAssertEqual(copyCount, 1)

        // 6. Clearing text content during edit removes the annotation
        view.handleMouseDown(at: movedCenter, clickCount: 2)
        XCTAssertTrue(view.isTextEditing)
        view.textField?.stringValue = "   "
        view.commitInlineTextIfNeeded()
        XCTAssertTrue(doc.items.isEmpty)
    }

    func testPenStrokeDraggingToMove() {
        _ = NSApplication.shared
        let img = makeTopRedBottomBlueImage(width: 400, height: 300)
        let display = DisplayInfo(displayID: 1,
                                  frameCG: CGRect(x: 0, y: 0, width: 400, height: 300),
                                  pixelWidth: 400, pixelHeight: 300, scale: 1, image: img)
        let view = OverlayView(display: display)

        var doc = AnnotationDocument()
        view.onAnnotationAdded = { ann in
            doc.add(ann)
            view.annotations = doc.items
        }
        view.onAnnotationUpdated = { idx, ann in
            doc.update(at: idx, with: ann)
            view.annotations = doc.items
        }
        view.onAnnotationRemoved = { idx in
            doc.remove(at: idx)
            view.annotations = doc.items
        }

        // Lock selection (50, 50) -> (350, 250)
        view.handleMouseDown(at: CGPoint(x: 50, y: 50))
        view.handleMouseDragged(to: CGPoint(x: 350, y: 250))
        view.handleMouseUp(at: CGPoint(x: 350, y: 250))

        // Draw a horizontal pen stroke from (100, 120) to (180, 120)
        view.currentTool = .pen
        view.handleMouseDown(at: CGPoint(x: 100, y: 120))
        view.handleMouseDragged(to: CGPoint(x: 140, y: 120))
        view.handleMouseDragged(to: CGPoint(x: 180, y: 120))
        view.handleMouseUp(at: CGPoint(x: 180, y: 120))

        XCTAssertEqual(doc.items.count, 1)
        XCTAssertEqual(view.selectedAnnotationIndex, 0)
        guard case let .pen(pts0, _, _) = doc.items[0] else {
            return XCTFail("Expected pen annotation")
        }

        // Drag pen stroke by (+35, +25)
        view.handleMouseDown(at: CGPoint(x: 140, y: 120))
        view.handleMouseDragged(to: CGPoint(x: 175, y: 145))
        view.handleMouseUp(at: CGPoint(x: 175, y: 145))

        guard case let .pen(pts1, _, _) = doc.items[0] else {
            return XCTFail("Expected moved pen annotation")
        }
        XCTAssertEqual(pts1.count, pts0.count)
        for (p0, p1) in zip(pts0, pts1) {
            XCTAssertEqual(p1.x, p0.x + 35, accuracy: 1)
            XCTAssertEqual(p1.y, p0.y + 25, accuracy: 1)
        }

        // Delete selected pen stroke
        XCTAssertTrue(view.deleteSelectedAnnotationIfNeeded())
        XCTAssertTrue(doc.items.isEmpty)
    }

    func testRectAndEllipseDirectResizeAndMove() {
        _ = NSApplication.shared
        let img = makeTopRedBottomBlueImage(width: 400, height: 300)
        let display = DisplayInfo(displayID: 1,
                                  frameCG: CGRect(x: 0, y: 0, width: 400, height: 300),
                                  pixelWidth: 400, pixelHeight: 300, scale: 1, image: img)
        let view = OverlayView(display: display)

        var doc = AnnotationDocument()
        view.onAnnotationAdded = { ann in
            doc.add(ann)
            view.annotations = doc.items
        }
        view.onAnnotationUpdated = { idx, ann in
            doc.update(at: idx, with: ann)
            view.annotations = doc.items
        }
        view.onAnnotationRemoved = { idx in
            doc.remove(at: idx)
            view.annotations = doc.items
        }

        // Lock selection (50, 50) -> (350, 250) (pixel size 300 x 200)
        view.handleMouseDown(at: CGPoint(x: 50, y: 50))
        view.handleMouseDragged(to: CGPoint(x: 350, y: 250))
        view.handleMouseUp(at: CGPoint(x: 350, y: 250))

        // 1. Draw rect (100, 100) -> (180, 160) in view => (50, 50, 80, 60) in selection pixels
        view.currentTool = .rect
        view.handleMouseDown(at: CGPoint(x: 100, y: 100))
        view.handleMouseDragged(to: CGPoint(x: 180, y: 160))
        view.handleMouseUp(at: CGPoint(x: 180, y: 160))
        XCTAssertEqual(doc.items.count, 1)
        XCTAssertEqual(view.selectedAnnotationIndex, 0)

        // 2. Enlarge rect via bottom-right corner handle (180, 160) -> (210, 185) => (+30, +25)
        view.handleMouseDown(at: CGPoint(x: 180, y: 160))
        view.handleMouseDragged(to: CGPoint(x: 210, y: 185))
        view.handleMouseUp(at: CGPoint(x: 210, y: 185))
        guard case let .rect(r1, _, _) = doc.items[0] else { return XCTFail("Expected rect") }
        XCTAssertEqual(r1.origin.x, 50, accuracy: 1)
        XCTAssertEqual(r1.origin.y, 50, accuracy: 1)
        XCTAssertEqual(r1.width, 110, accuracy: 1)
        XCTAssertEqual(r1.height, 85, accuracy: 1)

        // 3. Shrink rect via top-left corner handle (100, 100) -> (120, 115) => origin + (20, 15), size - (20, 15)
        view.handleMouseDown(at: CGPoint(x: 100, y: 100))
        view.handleMouseDragged(to: CGPoint(x: 120, y: 115))
        view.handleMouseUp(at: CGPoint(x: 120, y: 115))
        guard case let .rect(r2, _, _) = doc.items[0] else { return XCTFail("Expected rect") }
        XCTAssertEqual(r2.origin.x, 70, accuracy: 1)
        XCTAssertEqual(r2.origin.y, 65, accuracy: 1)
        XCTAssertEqual(r2.width, 90, accuracy: 1)
        XCTAssertEqual(r2.height, 70, accuracy: 1)

        // 4. Move rect by grabbing its top edge away from corner/mid handles:
        //    rect in view is (120, 115) -> (210, 185), midX=165. Grab at (142, 115) and drag by (+20, -15)
        view.handleMouseDown(at: CGPoint(x: 142, y: 115))
        view.handleMouseDragged(to: CGPoint(x: 162, y: 100))
        view.handleMouseUp(at: CGPoint(x: 162, y: 100))
        guard case let .rect(r3, _, _) = doc.items[0] else { return XCTFail("Expected moved rect") }
        XCTAssertEqual(r3.origin.x, 90, accuracy: 1)
        XCTAssertEqual(r3.origin.y, 50, accuracy: 1)
        XCTAssertEqual(r3.width, 90, accuracy: 1, "Moving rect must preserve width")
        XCTAssertEqual(r3.height, 70, accuracy: 1, "Moving rect must preserve height")

        // 5. Switch to ellipse tool and draw an ellipse in empty space (245, 120) -> (315, 180) => pixel (195, 70, 70, 60)
        view.currentTool = .ellipse
        view.handleMouseDown(at: CGPoint(x: 245, y: 120))
        view.handleMouseDragged(to: CGPoint(x: 315, y: 180))
        view.handleMouseUp(at: CGPoint(x: 315, y: 180))
        XCTAssertEqual(doc.items.count, 2)
        XCTAssertEqual(view.selectedAnnotationIndex, 1)

        // 6. Enlarge ellipse via right edge handle (315, 150) -> (345, 150) => width becomes 100
        view.handleMouseDown(at: CGPoint(x: 315, y: 150))
        view.handleMouseDragged(to: CGPoint(x: 345, y: 150))
        view.handleMouseUp(at: CGPoint(x: 345, y: 150))
        guard case let .ellipse(e1, _, _) = doc.items[1] else { return XCTFail("Expected ellipse") }
        XCTAssertEqual(e1.origin.x, 195, accuracy: 1)
        XCTAssertEqual(e1.origin.y, 70, accuracy: 1)
        XCTAssertEqual(e1.width, 100, accuracy: 1)
        XCTAssertEqual(e1.height, 60, accuracy: 1)

        // 7. Move ellipse by grabbing its top-right arc (away from handles) while in selection mode (currentTool = nil)
        view.currentTool = nil
        // Ellipse in view: x in [245, 345] (cx=295, rx=50), y in [120, 180] (cy=150, ry=30).
        // Point on ellipse at angle -pi/4: (295 + 50*0.707, 150 - 30*0.707) ≈ (330, 129)
        view.handleMouseDown(at: CGPoint(x: 330, y: 129))
        view.handleMouseDragged(to: CGPoint(x: 310, y: 149))
        view.handleMouseUp(at: CGPoint(x: 310, y: 149))
        guard case let .ellipse(e2, _, _) = doc.items[1] else { return XCTFail("Expected moved ellipse") }
        XCTAssertEqual(e2.origin.x, 175, accuracy: 1)
        XCTAssertEqual(e2.origin.y, 90, accuracy: 1)
        XCTAssertEqual(e2.width, 100, accuracy: 1)
        XCTAssertEqual(e2.height, 60, accuracy: 1)

        // 8. Mosaic tool draws over existing shapes without moving them
        view.currentTool = .mosaic
        view.handleMouseDown(at: CGPoint(x: 140, y: 100))
        view.handleMouseDragged(to: CGPoint(x: 180, y: 140))
        view.handleMouseUp(at: CGPoint(x: 180, y: 140))
        XCTAssertEqual(doc.items.count, 3)
        XCTAssertEqual(doc.items[0], .rect(r3, color: .red, lineWidth: 8))
    }

    func testMosaicCanBeSelectedMovedResizedAndDeselected() {
        _ = NSApplication.shared
        let img = makeTopRedBottomBlueImage(width: 400, height: 300)
        let display = DisplayInfo(displayID: 1,
                                  frameCG: CGRect(x: 0, y: 0, width: 400, height: 300),
                                  pixelWidth: 400, pixelHeight: 300, scale: 1, image: img)
        let view = OverlayView(display: display)

        var doc = AnnotationDocument()
        view.onAnnotationAdded = { ann in
            doc.add(ann)
            view.annotations = doc.items
        }
        view.onAnnotationUpdated = { idx, ann in
            doc.update(at: idx, with: ann)
            view.annotations = doc.items
        }
        view.onAnnotationRemoved = { idx in
            doc.remove(at: idx)
            view.annotations = doc.items
        }

        view.handleMouseDown(at: CGPoint(x: 50, y: 50))
        view.handleMouseDragged(to: CGPoint(x: 350, y: 250))
        view.handleMouseUp(at: CGPoint(x: 350, y: 250))

        view.currentTool = .mosaic
        view.handleMouseDown(at: CGPoint(x: 80, y: 80))
        view.handleMouseDragged(to: CGPoint(x: 160, y: 140))
        view.handleMouseUp(at: CGPoint(x: 160, y: 140))
        XCTAssertEqual(doc.items.count, 1)
        XCTAssertEqual(view.selectedAnnotationIndex, 0)
        guard case let .mosaic(created, _) = doc.items[0] else { return XCTFail("Expected mosaic") }
        XCTAssertEqual(created.origin.x, 30, accuracy: 1)
        XCTAssertEqual(created.origin.y, 30, accuracy: 1)
        XCTAssertEqual(created.width, 80, accuracy: 1)
        XCTAssertEqual(created.height, 60, accuracy: 1)

        // Mosaic tool stays active after drawing; the selected mosaic must still be draggable.
        view.handleMouseDown(at: CGPoint(x: 120, y: 110))
        view.handleMouseDragged(to: CGPoint(x: 140, y: 130))
        view.handleMouseUp(at: CGPoint(x: 140, y: 130))
        XCTAssertEqual(view.selectedAnnotationIndex, 0)
        guard case let .mosaic(moved, _) = doc.items[0] else { return XCTFail("Expected moved mosaic") }
        XCTAssertEqual(moved.origin.x, 50, accuracy: 1)
        XCTAssertEqual(moved.origin.y, 50, accuracy: 1)

        view.handleMouseDown(at: CGPoint(x: 180, y: 160))
        view.handleMouseDragged(to: CGPoint(x: 200, y: 180))
        view.handleMouseUp(at: CGPoint(x: 200, y: 180))
        guard case let .mosaic(resized, _) = doc.items[0] else { return XCTFail("Expected resized mosaic") }
        XCTAssertEqual(resized.width, 100, accuracy: 2)
        XCTAssertEqual(resized.height, 80, accuracy: 2)

        XCTAssertTrue(view.deleteSelectedAnnotationIfNeeded())
        XCTAssertTrue(doc.items.isEmpty)
        XCTAssertNil(view.selectedAnnotationIndex)

        view.currentTool = .mosaic
        view.handleMouseDown(at: CGPoint(x: 80, y: 80))
        view.handleMouseDragged(to: CGPoint(x: 160, y: 140))
        view.handleMouseUp(at: CGPoint(x: 160, y: 140))
        XCTAssertEqual(view.selectedAnnotationIndex, 0)

        view.handleMouseDown(at: CGPoint(x: 200, y: 200))
        view.handleMouseUp(at: CGPoint(x: 200, y: 200))
        XCTAssertNil(view.selectedAnnotationIndex, "Clicking empty selection space should clear mosaic focus")

        view.handleMouseDown(at: CGPoint(x: 120, y: 110))
        view.handleMouseUp(at: CGPoint(x: 120, y: 110))
        XCTAssertEqual(view.selectedAnnotationIndex, 0, "Mosaic tool should still be able to select an existing mosaic")
    }

    @MainActor
    func testPinWindowPreservedInCaptureAndVisibleAcrossOverlay() {
        _ = NSApplication.shared
        let img = makeTopRedBottomBlueImage(width: 80, height: 80)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 900
        let pin = PinWindowController(
            image: img,
            atScreenRect: CGRect(x: 100, y: 100, width: 80, height: 80),
            primaryHeight: primaryHeight
        )
        pin.show()
        defer { pin.close() }

        guard let pinID = pin.windowID else {
            return XCTFail("Expected PinWindowController to have a valid CGWindowID after show()")
        }
        XCTAssertTrue(pin.isVisible)
        XCTAssertTrue(PinWindowController.activeWindowIDs().contains(pinID))

        // Capture exclusion should exclude auxiliary/overlay windows but preserve active pin windows.
        let fakeOverlayID: CGWindowID = pinID &+ 100
        let fakeMenuID: CGWindowID = pinID &+ 200
        let excluded = CaptureService.excludedWindowIDs(
            ownWindowIDs: [pinID, fakeOverlayID, fakeMenuID],
            preservedWindowIDs: PinWindowController.activeWindowIDs(),
            excludingOwnWindows: true
        )
        XCTAssertFalse(excluded.contains(pinID), "Pinned window must not be excluded from screen capture")
        XCTAssertEqual(excluded, Set([fakeOverlayID, fakeMenuID]))

        XCTAssertTrue(
            CaptureService.excludedWindowIDs(
                ownWindowIDs: [pinID, fakeOverlayID],
                preservedWindowIDs: PinWindowController.activeWindowIDs(),
                excludingOwnWindows: false
            ).isEmpty
        )

        // Simulate an OverlayPanel appearing above the pin and dismissing.
        let overlay = OverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 300),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        overlay.isFloatingPanel = true
        overlay.hidesOnDeactivate = false
        overlay.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
        overlay.makeKeyAndOrderFront(nil)
        overlay.orderOut(nil)

        XCTAssertFalse(pin.isClosed)
        XCTAssertTrue(pin.isVisible)
        XCTAssertTrue(PinWindowController.activeWindowIDs().contains(pinID))

        pin.close()
        XCTAssertTrue(pin.isClosed)
        XCTAssertFalse(PinWindowController.activeWindowIDs().contains(pinID))
    }

    @MainActor
    func testPinWindowRendersSelfShadowAndHoverCloseButton() {
        _ = NSApplication.shared
        let img = makeTopRedBottomBlueImage(width: 120, height: 100)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 900
        let screenRectCG = CGRect(x: 150, y: 120, width: 120, height: 100)
        let pin = PinWindowController(image: img, atScreenRect: screenRectCG, primaryHeight: primaryHeight)
        pin.show()
        defer { pin.close() }

        guard let view = pin.imageView, let frame = pin.windowFrame else {
            return XCTFail("Expected PinWindowController view and frame")
        }

        // 1. Pinned image content must align exactly with the original selection rect on screen.
        let expectedAppKit = appKitRect(fromCG: screenRectCG, primaryHeight: primaryHeight)
        XCTAssertEqual(frame.minX + view.imageRect.minX, expectedAppKit.minX, accuracy: 0.5)
        XCTAssertEqual(frame.minY + view.imageRect.minY, expectedAppKit.minY, accuracy: 0.5)
        XCTAssertEqual(view.imageRect.width, expectedAppKit.width, accuracy: 0.5)
        XCTAssertEqual(view.imageRect.height, expectedAppKit.height, accuracy: 0.5)

        // 2. Shadow padding outside imageRect must render non-zero dark shadow pixels.
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return XCTFail("Failed to allocate bitmap rep for shadowed PinImageView")
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let rendered = rep.cgImage, let buf = PixelBuffer(image: rendered) else {
            return XCTFail("Failed to capture shadowed PinImageView render")
        }
        let scaleX = CGFloat(rendered.width) / view.bounds.width
        let scaleY = CGFloat(rendered.height) / view.bounds.height
        // Sample 6pt below the bottom edge of imageRect (in top-left PixelBuffer coordinates).
        let sampleX = Int((view.imageRect.midX * scaleX).rounded())
        let sampleYBelow = Int(((view.bounds.height - (view.imageRect.minY - 6)) * scaleY).rounded())
        let shadowPixel = buf.color(x: sampleX, y: sampleYBelow).components!
        XCTAssertGreaterThan(shadowPixel[3], 0.05, "Expected visible drop shadow below pinned image, got rgba=\(shadowPixel)")

        // 3. Hit-testing ignores transparent shadow margin and hits imageRect / hover close button.
        XCTAssertNil(view.hitTest(NSPoint(x: 2, y: 2)))
        XCTAssertTrue(view.hitTest(NSPoint(x: view.imageRect.midX, y: view.imageRect.midY)) === view)

        // 4. Close button is hidden by default, shows on hover, hides on exit, and closes pin when triggered.
        XCTAssertFalse(view.isCloseButtonVisible)
        view.setHovering(true, animated: false)
        XCTAssertTrue(view.isCloseButtonVisible)
        let btnCenter = NSPoint(x: view.closeButtonFrame.midX, y: view.closeButtonFrame.midY)
        let hitClose = view.hitTest(btnCenter)
        XCTAssertNotNil(hitClose)
        XCTAssertFalse(hitClose === view, "Hover close button should intercept clicks before PinImageView")

        view.setHovering(false, animated: false)
        XCTAssertFalse(view.isCloseButtonVisible)

        view.setHovering(true, animated: false)
        view.triggerCloseButton()
        XCTAssertTrue(pin.isClosed)
    }

    @MainActor
    func testPinWindowEdgeCornerResizeAndEightWayCursors() {
        _ = NSApplication.shared
        let img = makeTopRedBottomBlueImage(width: 240, height: 200)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 900
        let screenRectCG = CGRect(x: 200, y: 150, width: 120, height: 100)
        let pin = PinWindowController(image: img, atScreenRect: screenRectCG, primaryHeight: primaryHeight)
        pin.show()
        defer { pin.close() }

        guard let view = pin.imageView, let pinID = pin.windowID else {
            return XCTFail("Expected PinWindowController imageView and windowID")
        }
        let winNum = Int(pinID)

        // 1. Verify all 8 resize handles are detected around imageRect and map to expected 8-way cursors.
        let r = view.imageRect
        let handlePoints: [(SelectionHitTarget, NSPoint)] = [
            (.topLeft, NSPoint(x: r.minX, y: r.maxY)),
            (.top, NSPoint(x: r.midX, y: r.maxY + 3)),
            (.topRight, NSPoint(x: r.maxX + 3, y: r.maxY + 3)),
            (.right, NSPoint(x: r.maxX + 3, y: r.midY)),
            (.bottomRight, NSPoint(x: r.maxX, y: r.minY)),
            (.bottom, NSPoint(x: r.midX, y: r.minY - 3)),
            (.bottomLeft, NSPoint(x: r.minX, y: r.minY)),
            (.left, NSPoint(x: r.minX - 3, y: r.midY))
        ]
        var cursors: [SelectionHitTarget: NSCursor] = [:]
        for (expected, pt) in handlePoints {
            XCTAssertEqual(view.resizeHitTarget(at: pt), expected, "Expected \(expected) at \(pt)")
            cursors[expected] = view.cursor(at: pt)
        }

        XCTAssertEqual(cursors[.topLeft], cursors[.bottomRight])
        XCTAssertEqual(cursors[.topRight], cursors[.bottomLeft])
        XCTAssertEqual(cursors[.left], cursors[.right])
        XCTAssertEqual(cursors[.top], cursors[.bottom])
        XCTAssertNotEqual(cursors[.topLeft], cursors[.topRight])
        XCTAssertNotEqual(cursors[.left], cursors[.top])
        XCTAssertNotEqual(cursors[.topLeft], cursors[.left])
        XCTAssertEqual(view.cursor(at: NSPoint(x: r.midX, y: r.midY)), NSCursor.arrow)

        // Hover close button keeps priority over top-right resize handle.
        view.setHovering(true, animated: false)
        let closeCenter = NSPoint(x: view.closeButtonFrame.midX, y: view.closeButtonFrame.midY)
        XCTAssertNil(view.resizeHitTarget(at: closeCenter))
        XCTAssertEqual(view.cursor(at: closeCenter), NSCursor.pointingHand)
        view.setHovering(false, animated: false)

        func makeMouseEvent(_ type: NSEvent.EventType, viewPoint: NSPoint, flags: NSEvent.ModifierFlags = [], clickCount: Int = 1) -> NSEvent {
            let winPoint = view.convert(viewPoint, to: nil)
            return NSEvent.mouseEvent(
                with: type,
                location: winPoint,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: winNum,
                context: nil,
                eventNumber: 0,
                clickCount: clickCount,
                pressure: type == .leftMouseUp ? 0 : 1
            )!
        }

        // 2. Corner drag scales proportionally (1.2x aspect) and keeps opposite corner anchored.
        let initialFrame = pin.windowFrame!
        let brStart = NSPoint(x: r.maxX, y: r.minY)
        view.mouseDown(with: makeMouseEvent(.leftMouseDown, viewPoint: brStart))
        view.mouseDragged(with: makeMouseEvent(.leftMouseDragged, viewPoint: NSPoint(x: brStart.x + 60, y: brStart.y - 10)))
        view.mouseUp(with: makeMouseEvent(.leftMouseUp, viewPoint: NSPoint(x: brStart.x + 60, y: brStart.y - 10)))

        let afterCornerFrame = pin.windowFrame!
        let insets = PinWindowController.shadowInsets
        let afterCornerImageW = afterCornerFrame.width - insets.left - insets.right
        let afterCornerImageH = afterCornerFrame.height - insets.top - insets.bottom
        XCTAssertEqual(afterCornerImageW, 180, accuracy: 0.5)
        XCTAssertEqual(afterCornerImageH, 150, accuracy: 0.5)
        XCTAssertEqual(afterCornerFrame.minX, initialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(afterCornerFrame.maxY, initialFrame.maxY, accuracy: 0.5)

        // activeImageRectsCG must dynamically reflect the resized pin bounds.
        if let activeCG = PinWindowController.activeImageRectsCG(primaryHeight: primaryHeight)[pinID] {
            XCTAssertEqual(activeCG.width, 180, accuracy: 0.5)
            XCTAssertEqual(activeCG.height, 150, accuracy: 0.5)
        } else {
            XCTFail("Expected activeImageRectsCG to include resized pin window")
        }

        // 3. Edge drag also enforces fixed 1.2x aspect ratio while anchoring opposite edge center.
        let r2 = view.imageRect
        let rightStart = NSPoint(x: r2.maxX, y: r2.midY)
        view.mouseDown(with: makeMouseEvent(.leftMouseDown, viewPoint: rightStart))
        view.mouseDragged(with: makeMouseEvent(.leftMouseDragged, viewPoint: NSPoint(x: rightStart.x - 60, y: rightStart.y)))
        view.mouseUp(with: makeMouseEvent(.leftMouseUp, viewPoint: NSPoint(x: rightStart.x - 60, y: rightStart.y)))

        let afterEdgeFrame = pin.windowFrame!
        XCTAssertEqual(afterEdgeFrame.width - insets.left - insets.right, 120, accuracy: 0.5)
        XCTAssertEqual(afterEdgeFrame.height - insets.top - insets.bottom, 100, accuracy: 0.5)
        XCTAssertEqual(afterEdgeFrame.minX, afterCornerFrame.minX, accuracy: 0.5)

        // 4. Top-left drag (even with Shift) stays locked to the 1.2x aspect ratio.
        let r3 = view.imageRect
        let tlStart = NSPoint(x: r3.minX, y: r3.maxY)
        view.mouseDown(with: makeMouseEvent(.leftMouseDown, viewPoint: tlStart))
        view.mouseDragged(with: makeMouseEvent(.leftMouseDragged, viewPoint: NSPoint(x: tlStart.x - 60, y: tlStart.y + 10), flags: [.shift]))
        view.mouseUp(with: makeMouseEvent(.leftMouseUp, viewPoint: NSPoint(x: tlStart.x - 60, y: tlStart.y + 10), flags: [.shift]))

        let afterTLFrame = pin.windowFrame!
        XCTAssertEqual(afterTLFrame.width - insets.left - insets.right, 180, accuracy: 0.5)
        XCTAssertEqual(afterTLFrame.height - insets.top - insets.bottom, 150, accuracy: 0.5)
        XCTAssertEqual(afterTLFrame.maxX, afterEdgeFrame.maxX, accuracy: 0.5)
        XCTAssertEqual(afterTLFrame.minY, afterEdgeFrame.minY, accuracy: 0.5)

        // 5. Double-clicking a resize border must not close the pin; double-clicking interior closes it.
        let r4 = view.imageRect
        view.mouseDown(with: makeMouseEvent(.leftMouseDown, viewPoint: NSPoint(x: r4.maxX, y: r4.midY), clickCount: 2))
        view.mouseUp(with: makeMouseEvent(.leftMouseUp, viewPoint: NSPoint(x: r4.maxX, y: r4.midY), clickCount: 2))
        XCTAssertFalse(pin.isClosed)

        view.mouseDown(with: makeMouseEvent(.leftMouseDown, viewPoint: NSPoint(x: r4.midX, y: r4.midY), clickCount: 2))
        XCTAssertTrue(pin.isClosed)
    }

    @MainActor
    func testOverlayControllerSaveDialogCancelPreservesOverlayAndConfirmWritesAnnotatedPNG() throws {
        _ = NSApplication.shared
        let suiteName = "AlmaSnap.OverlaySaveTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let targetDir = FileManager.default.temporaryDirectory.appendingPathComponent("almasnap_overlay_save_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: targetDir) }

        // Solid blue 400x400 image on a 200x200pt 2x Retina display so any red annotation stands out clearly.
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0, 0, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
        let displayImg = ctx.makeImage()!

        let display = DisplayInfo(
            displayID: 1,
            frameCG: CGRect(x: 0, y: 0, width: 200, height: 200),
            pixelWidth: 400,
            pixelHeight: 400,
            scale: 2,
            image: displayImg
        )

        let controller = OverlayController.shared
        controller.finish()
        let prevDefaults = controller.saveDefaults
        let prevPresenter = controller.savePanelPresenter
        let prevOnFinish = controller.onFinish
        defer {
            controller.saveDefaults = prevDefaults
            controller.savePanelPresenter = prevPresenter
            controller.onFinish = prevOnFinish
            controller.finish()
        }

        controller.saveDefaults = defaults
        var finishCount = 0
        controller.onFinish = { finishCount += 1 }
        controller.present(displays: [display])

        guard let view = controller.currentActiveView else {
            return XCTFail("Expected active OverlayView after present(displays:)")
        }

        // Lock a 100x80pt selection (= 200x160px @2x) and draw a red rectangle annotation.
        view.handleMouseDown(at: CGPoint(x: 20, y: 20))
        view.handleMouseDragged(to: CGPoint(x: 120, y: 100))
        view.handleMouseUp(at: CGPoint(x: 120, y: 100))
        XCTAssertEqual(controller.state, .locked)

        view.currentTool = .rect
        view.handleMouseDown(at: CGPoint(x: 35, y: 35))
        view.handleMouseDragged(to: CGPoint(x: 105, y: 85))
        view.handleMouseUp(at: CGPoint(x: 105, y: 85))
        XCTAssertEqual(view.annotations.count, 1)

        // 1. User clicks Save, then cancels in native Save panel -> overlay must stay open with annotations intact.
        var sawLoweredPanels = false
        var sawPresentingFlag = false
        var cancelInitialDir: URL?
        var cancelDefaultName: String?
        controller.savePanelPresenter = { dir, name in
            cancelInitialDir = dir
            cancelDefaultName = name
            sawPresentingFlag = controller.isPresentingSavePanel
            sawLoweredPanels = !controller.currentPanels.isEmpty
                && controller.currentPanels.allSatisfy { $0.level == .normal && $0.ignoresMouseEvents }
            return nil
        }

        let cancelledURL = controller.saveResult()
        XCTAssertNil(cancelledURL)
        XCTAssertTrue(sawPresentingFlag)
        XCTAssertTrue(sawLoweredPanels, "Overlay panels should lower below NSSavePanel while Save dialog is open")
        XCTAssertEqual(cancelInitialDir?.standardizedFileURL, ExportService.desktopDirectory.standardizedFileURL)
        XCTAssertTrue(cancelDefaultName?.hasSuffix("@2x.png") == true)
        XCTAssertEqual(controller.state, .locked, "Cancelling Save dialog must keep screenshot mode active")
        XCTAssertFalse(controller.isPresentingSavePanel)
        XCTAssertEqual(finishCount, 0)
        XCTAssertEqual(view.annotations.count, 1, "Annotations must not be lost when Save dialog is cancelled")
        XCTAssertTrue(controller.currentPanels.allSatisfy { $0.level == OverlayController.overlayWindowLevel && !$0.ignoresMouseEvents })

        // 2. User clicks Save and confirms destination -> writes annotated PNG and exits screenshot mode.
        let chosenURL = targetDir.appendingPathComponent("wechat_style_save.png")
        controller.savePanelPresenter = { _, _ in
            SaveDestination(url: chosenURL, format: .png)
        }

        let savedURL = controller.saveResult()
        XCTAssertEqual(savedURL?.standardizedFileURL, chosenURL.standardizedFileURL)
        XCTAssertEqual(controller.state, .idle, "Confirming Save must exit screenshot mode")
        XCTAssertEqual(finishCount, 1)
        XCTAssertEqual(
            ExportService.preferredSaveDirectory(defaults: defaults).standardizedFileURL,
            targetDir.standardizedFileURL
        )

        let data = try Data(contentsOf: chosenURL)
        guard let rep = NSBitmapImageRep(data: data), let savedCG = rep.cgImage, let buf = PixelBuffer(image: savedCG) else {
            return XCTFail("Saved file must be a valid decodable PNG")
        }
        XCTAssertEqual(savedCG.width, 200)
        XCTAssertEqual(savedCG.height, 160)

        // Verify red rectangle annotation is baked into the saved PNG.
        var redPixels = 0
        for y in 0..<savedCG.height {
            for x in 0..<savedCG.width {
                let c = buf.color(x: x, y: y).components!
                if c[0] > 0.7 && c[1] < 0.45 && c[2] < 0.45 {
                    redPixels += 1
                }
            }
        }
        XCTAssertGreaterThan(redPixels, 50, "Saved PNG should contain the drawn red rectangle annotation")
    }

    @MainActor
    func testPinWindowSaveImageUsesSavePanelPresenter() throws {
        _ = NSApplication.shared
        let suiteName = "AlmaSnap.PinSaveTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let targetDir = FileManager.default.temporaryDirectory.appendingPathComponent("almasnap_pin_save_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: targetDir) }

        let img = makeTopRedBottomBlueImage(width: 160, height: 120)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 900
        let pin = PinWindowController(
            image: img,
            atScreenRect: CGRect(x: 100, y: 100, width: 80, height: 60),
            primaryHeight: primaryHeight
        )
        pin.show()
        defer { pin.close() }

        let cancelled = pin.saveImage(defaults: defaults) { dir, name in
            XCTAssertEqual(dir.standardizedFileURL, ExportService.desktopDirectory.standardizedFileURL)
            XCTAssertTrue(name.hasSuffix("@2x.png"))
            return nil
        }
        XCTAssertNil(cancelled)
        XCTAssertFalse(pin.isClosed)

        let chosenURL = targetDir.appendingPathComponent("pinned.png")
        let saved = pin.saveImage(defaults: defaults) { _, _ in
            SaveDestination(url: chosenURL, format: .png)
        }
        XCTAssertEqual(saved?.standardizedFileURL, chosenURL.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: chosenURL.path))
        XCTAssertFalse(pin.isClosed, "Saving a pinned screenshot should keep the pin open")
    }

    @MainActor
    func testStepToolShortcutSequentialPlacementRenumberDragAndRapidClicks() throws {
        _ = NSApplication.shared
        let img = makeTopRedBottomBlueImage(width: 600, height: 400)
        let display = DisplayInfo(
            displayID: 1,
            frameCG: CGRect(x: 0, y: 0, width: 300, height: 200),
            pixelWidth: 600,
            pixelHeight: 400,
            scale: 2,
            image: img
        )

        let controller = OverlayController.shared
        controller.finish()
        defer { controller.finish() }

        controller.present(displays: [display])
        guard let view = controller.currentActiveView else {
            return XCTFail("Expected active OverlayView")
        }

        // Lock a 240x160pt selection (480x320px @2x).
        view.handleMouseDown(at: CGPoint(x: 20, y: 20))
        view.handleMouseDragged(to: CGPoint(x: 260, y: 180))
        view.handleMouseUp(at: CGPoint(x: 260, y: 180))
        XCTAssertEqual(controller.state, .locked)

        // Pressing 'n' activates the step tool.
        let keyN = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "n",
            charactersIgnoringModifiers: "n",
            isARepeat: false,
            keyCode: 45
        ))
        XCTAssertTrue(controller.handleKey(keyN))
        XCTAssertEqual(view.currentTool, .step)
        XCTAssertEqual(view.nextStepNumber, 1)

        // Place steps 1, 2, 3 — including rapid clickCount == 2 so we verify it never triggers double-click copy.
        view.handleMouseDown(at: CGPoint(x: 60, y: 60), clickCount: 1)
        view.handleMouseUp(at: CGPoint(x: 60, y: 60))
        view.handleMouseDown(at: CGPoint(x: 120, y: 60), clickCount: 2)
        view.handleMouseUp(at: CGPoint(x: 120, y: 60))
        view.handleMouseDown(at: CGPoint(x: 180, y: 60), clickCount: 1)
        view.handleMouseUp(at: CGPoint(x: 180, y: 60))

        XCTAssertEqual(controller.state, .locked, "Rapid clicks in step mode must not exit via double-click copy")
        XCTAssertEqual(view.annotations.count, 3)
        XCTAssertEqual(view.nextStepNumber, 4)

        func stepNumbers(_ items: [Annotation]) -> [Int] {
            items.compactMap {
                if case .step(let n, _, _, _) = $0 { return n }
                return nil
            }
        }
        XCTAssertEqual(stepNumbers(view.annotations), [1, 2, 3])

        // Drag step 2 downward by +30pt (+60px @2x).
        view.handleMouseDown(at: CGPoint(x: 120, y: 60), clickCount: 1)
        view.handleMouseDragged(to: CGPoint(x: 120, y: 90))
        view.handleMouseUp(at: CGPoint(x: 120, y: 90))
        XCTAssertEqual(view.selectedAnnotationIndex, 1)
        if case let .step(n, center, _, _) = view.annotations[1] {
            XCTAssertEqual(n, 2)
            XCTAssertEqual(center.x, 200, accuracy: 0.5)
            XCTAssertEqual(center.y, 140, accuracy: 0.5)
        } else {
            XCTFail("Expected moved step 2 at index 1")
        }

        // Delete selected step 2 -> step 3 auto-renumbers to 2, next becomes 3.
        XCTAssertTrue(view.deleteSelectedAnnotationIfNeeded())
        XCTAssertEqual(stepNumbers(view.annotations), [1, 2])
        XCTAssertEqual(view.nextStepNumber, 3)

        // Place another step -> becomes 3.
        view.handleMouseDown(at: CGPoint(x: 220, y: 120), clickCount: 1)
        view.handleMouseUp(at: CGPoint(x: 220, y: 120))
        XCTAssertEqual(stepNumbers(view.annotations), [1, 2, 3])

        // Undo new step 3, then undo deletion of step 2 -> restores original [1, 2, 3] with moved step 2 intact.
        controller.undo()
        XCTAssertEqual(stepNumbers(view.annotations), [1, 2])
        controller.undo()
        XCTAssertEqual(stepNumbers(view.annotations), [1, 2, 3])
        if case let .step(n, center, _, _) = view.annotations[1] {
            XCTAssertEqual(n, 2)
            XCTAssertEqual(center.y, 140, accuracy: 0.5)
        } else {
            XCTFail("Expected restored moved step 2 after undo")
        }

        // Pressing 'n' again toggles the step tool off.
        XCTAssertTrue(controller.handleKey(keyN))
        XCTAssertNil(view.currentTool)
    }

    @MainActor
    func testEditingNonLastAnnotationAndStepHoverRenderCorrectly() {
        _ = NSApplication.shared
        let img = makeTopRedBottomBlueImage(width: 400, height: 300)
        let display = DisplayInfo(
            displayID: 1,
            frameCG: CGRect(x: 0, y: 0, width: 400, height: 300),
            pixelWidth: 400,
            pixelHeight: 300,
            scale: 1,
            image: img
        )
        let view = OverlayView(display: display)

        var doc = AnnotationDocument()
        view.onAnnotationAdded = { ann in
            doc.add(ann)
            view.annotations = doc.items
        }
        view.onAnnotationUpdated = { idx, ann in
            doc.update(at: idx, with: ann)
            view.annotations = doc.items
        }

        // Lock selection (40, 40) -> (360, 260)
        view.handleMouseDown(at: CGPoint(x: 40, y: 40))
        view.handleMouseDragged(to: CGPoint(x: 360, y: 260))
        view.handleMouseUp(at: CGPoint(x: 360, y: 260))

        // Add 2 annotations: rect #0 on left, rect #1 on right
        view.currentTool = .rect
        view.handleMouseDown(at: CGPoint(x: 60, y: 60))
        view.handleMouseDragged(to: CGPoint(x: 140, y: 120))
        view.handleMouseUp(at: CGPoint(x: 140, y: 120))

        view.handleMouseDown(at: CGPoint(x: 220, y: 60))
        view.handleMouseDragged(to: CGPoint(x: 300, y: 120))
        view.handleMouseUp(at: CGPoint(x: 300, y: 120))
        XCTAssertEqual(doc.items.count, 2)

        // Drag non-last annotation (index 0) and render mid-drag via cacheDisplay
        view.handleMouseDown(at: CGPoint(x: 100, y: 60))
        view.handleMouseDragged(to: CGPoint(x: 100, y: 100))
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return XCTFail("Failed to allocate bitmap rep")
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        XCTAssertNotNil(rep.cgImage)
        view.handleMouseUp(at: CGPoint(x: 100, y: 100))

        guard case let .rect(movedRect, _, _) = doc.items[0] else {
            return XCTFail("Expected moved first rect")
        }
        XCTAssertEqual(movedRect.origin.y, 60, accuracy: 1, "First rect should have moved down by +40")

        // Hover in step mode updates ghost smoothly and renders cleanly
        view.currentTool = .step
        view.handleMouseMoved(to: CGPoint(x: 180, y: 180))
        view.handleMouseMoved(to: CGPoint(x: 200, y: 200))
        view.cacheDisplay(in: view.bounds, to: rep)
        XCTAssertNotNil(rep.cgImage)

        // Cached committed image matches AnnotationRenderer.render output dimensions
        let committed = view.renderedCommittedImage()
        XCTAssertEqual(committed?.width, 320)
        XCTAssertEqual(committed?.height, 220)
    }

    @MainActor
    func testOverlayPanelRedrawsCanvasOnDragWithoutRedrawingBackdropOrGoingBlack() {
        _ = NSApplication.shared
        let img = makeTopRedBottomBlueImage(width: 240, height: 200)
        let display = DisplayInfo(
            displayID: 1,
            frameCG: CGRect(x: 0, y: 0, width: 240, height: 200),
            pixelWidth: 240,
            pixelHeight: 200,
            scale: 1,
            image: img
        )
        let panel = OverlayPanel(
            contentRect: NSRect(x: 80, y: 80, width: 240, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.isOpaque = true
        panel.backgroundColor = .clear
        let view = OverlayView(display: display)
        panel.contentView = view
        panel.orderFront(nil)
        defer {
            panel.orderOut(nil)
            panel.contentView = nil
        }

        func flushDisplay() {
            panel.displayIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }

        flushDisplay()
        let initialBackdropDraws = view.backdropDrawCountForTesting
        let initialCanvasDraws = view.canvasDrawCountForTesting
        XCTAssertGreaterThanOrEqual(initialBackdropDraws, 1, "Backdrop should draw display image on initial presentation")
        XCTAssertGreaterThanOrEqual(initialCanvasDraws, 1, "Canvas should draw dim overlay on initial presentation")

        // Verify the rendered view shows the upright dimmed display image (top red, bottom blue) — never solid black or flipped.
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            if let cg = rep.cgImage, let buf = PixelBuffer(image: cg) {
                let topPx = buf.color(x: cg.width / 2, y: cg.height / 4).components!
                let bottomPx = buf.color(x: cg.width / 2, y: cg.height * 3 / 4).components!
                XCTAssertGreaterThan(topPx[0], 0.4, "Top half should show dimmed red snapshot, not black, got \(topPx)")
                XCTAssertLessThan(topPx[2], 0.2)
                XCTAssertGreaterThan(bottomPx[2], 0.4, "Bottom half should show dimmed blue snapshot, not black, got \(bottomPx)")
                XCTAssertLessThan(bottomPx[0], 0.2)
            } else {
                XCTFail("Failed to inspect rendered OverlayView pixels")
            }
        } else {
            XCTFail("Failed to allocate bitmap rep")
        }

        // Re-baseline draw counts after cacheDisplay (which forces all subviews to draw into the offscreen bitmap).
        let backdropBeforeDrag = view.backdropDrawCountForTesting
        let canvasBeforeDrag = view.canvasDrawCountForTesting

        // Dragging a selection must invalidate & redraw canvasView on every step without redrawing backdropView.
        view.handleMouseDown(at: CGPoint(x: 20, y: 20))
        flushDisplay()
        view.handleMouseDragged(to: CGPoint(x: 120, y: 120))
        flushDisplay()
        view.handleMouseDragged(to: CGPoint(x: 180, y: 150))
        flushDisplay()
        XCTAssertGreaterThan(view.canvasDrawCountForTesting, canvasBeforeDrag + 1, "Canvas must redraw on every drag event")
        XCTAssertEqual(view.backdropDrawCountForTesting, backdropBeforeDrag, "Static backdrop must not redraw during drag")

        // Lock selection, switch to .step tool, and verify mouse movement repositions ghost without redrawing canvas or backdrop.
        view.handleMouseUp(at: CGPoint(x: 180, y: 150))
        flushDisplay()
        view.currentTool = .step
        flushDisplay()
        let canvasBeforeStepHover = view.canvasDrawCountForTesting
        let backdropBeforeStepHover = view.backdropDrawCountForTesting
        view.handleMouseMoved(to: CGPoint(x: 80, y: 80))
        flushDisplay()
        view.handleMouseMoved(to: CGPoint(x: 100, y: 90))
        flushDisplay()
        XCTAssertEqual(view.canvasDrawCountForTesting, canvasBeforeStepHover, "Moving cursor in step mode must not redraw full canvas")
        XCTAssertEqual(view.backdropDrawCountForTesting, backdropBeforeStepHover, "Moving cursor in step mode must not redraw backdrop")
    }

    func testAboutWindowMetadataAvatarAndController() {
        _ = NSApplication.shared

        XCTAssertEqual(AboutMetadata.formattedVersion(), "v0.1.3")
        XCTAssertEqual(AboutMetadata.primaryAuthor, "zafda")
        XCTAssertEqual(AboutMetadata.primaryAuthorSubtitle, "开源作者 · GitHub @zafda")
        XCTAssertEqual(
            AboutMetadata.coAuthors.map(\.name),
            ["Gemini 4 Neon", "DeepSeek V4.1 Flash (1214)"]
        )

        let controller = AboutWindowController()
        controller.window.layoutIfNeeded()
        XCTAssertEqual(controller.window.title, "关于 AlmaSnap")
        XCTAssertFalse(controller.window.isReleasedWhenClosed)
        XCTAssertGreaterThanOrEqual(controller.window.frame.width, 400)
        XCTAssertGreaterThan(controller.window.frame.height, 260)

        var closed = false
        controller.onClosed = { closed = true }
        controller.close()
        XCTAssertTrue(closed)
    }

    @MainActor
    func testPinImageViewScrollScaleFactorAndZoomBehavior() {
        // 1. Scroll direction & symmetry checks (traditional & natural scrolling)
        let upTraditional = PinImageView.scrollScaleFactor(deltaY: 2, hasPreciseScrollingDeltas: false, isDirectionInverted: false)
        let downTraditional = PinImageView.scrollScaleFactor(deltaY: -2, hasPreciseScrollingDeltas: false, isDirectionInverted: false)
        XCTAssertNotNil(upTraditional)
        XCTAssertNotNil(downTraditional)
        XCTAssertGreaterThan(upTraditional!, 1.0)
        XCTAssertLessThan(downTraditional!, 1.0)
        XCTAssertEqual(upTraditional! * downTraditional!, 1.0, accuracy: 0.0001)

        // Natural scrolling inverts deltaY from device; rolling wheel away (negative deltaY) should still zoom in.
        let upNatural = PinImageView.scrollScaleFactor(deltaY: -2, hasPreciseScrollingDeltas: false, isDirectionInverted: true)
        XCTAssertEqual(upNatural!, upTraditional!, accuracy: 0.0001)

        // Precise trackpad scroll gives smooth incremental zoom and ignores zero delta.
        let trackpadUp = PinImageView.scrollScaleFactor(deltaY: -10, hasPreciseScrollingDeltas: true, isDirectionInverted: true)
        XCTAssertNotNil(trackpadUp)
        XCTAssertGreaterThan(trackpadUp!, 1.0)
        XCTAssertLessThan(trackpadUp!, 1.15)
        XCTAssertNil(PinImageView.scrollScaleFactor(deltaY: 0, hasPreciseScrollingDeltas: true, isDirectionInverted: false))

        // 2. End-to-end PinWindowController zoom around cursor anchor
        _ = NSApplication.shared
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 900
        let safeY = max(120, (primaryHeight - 100) / 2)
        let img = makeTopRedBottomBlueImage(width: 240, height: 200)
        let pin = PinWindowController(
            image: img,
            atScreenRect: CGRect(x: 100, y: safeY, width: 120, height: 100),
            primaryHeight: primaryHeight
        )
        pin.show()
        defer { pin.close() }

        guard let iv = pin.imageView, let initialWinFrame = pin.windowFrame else {
            return XCTFail("Expected visible PinImageView and window frame")
        }
        let insets = PinWindowController.shadowInsets
        XCTAssertEqual(initialWinFrame.width, 120 + insets.left + insets.right, accuracy: 0.5)
        XCTAssertEqual(initialWinFrame.height, 100 + insets.top + insets.bottom, accuracy: 0.5)

        // Zoom in 1.5x anchored at image center
        let centerInView = NSPoint(x: iv.imageRect.midX, y: iv.imageRect.midY)
        XCTAssertTrue(iv.applyZoom(scaleFactor: 1.5, anchorInView: centerInView))
        guard let zoomedFrame = pin.windowFrame else {
            return XCTFail("Missing window frame after zoom")
        }
        XCTAssertEqual(zoomedFrame.width, 180 + insets.left + insets.right, accuracy: 0.5)
        XCTAssertEqual(zoomedFrame.height, 150 + insets.top + insets.bottom, accuracy: 0.5)
        XCTAssertEqual(zoomedFrame.midX, initialWinFrame.midX, accuracy: 0.5)
        XCTAssertEqual(zoomedFrame.midY, initialWinFrame.midY, accuracy: 0.5)

        // activeImageRectsCG reflects zoomed size
        if let wid = pin.windowID, let cgRect = PinWindowController.activeImageRectsCG(primaryHeight: primaryHeight)[wid] {
            XCTAssertEqual(cgRect.width, 180, accuracy: 0.5)
            XCTAssertEqual(cgRect.height, 150, accuracy: 0.5)
        }

        // Shrink aggressively clamps cleanly to minSide (40pt) preserving aspect ratio (1.2 -> 48x40)
        XCTAssertTrue(iv.applyZoom(scaleFactor: 0.05))
        guard let minFrame = pin.windowFrame else {
            return XCTFail("Missing window frame after min zoom")
        }
        XCTAssertEqual(minFrame.width, 48 + insets.left + insets.right, accuracy: 0.5)
        XCTAssertEqual(minFrame.height, 40 + insets.top + insets.bottom, accuracy: 0.5)
        // Further shrink is a no-op once clamped
        XCTAssertFalse(iv.applyZoom(scaleFactor: 0.5))
    }

    @MainActor
    func testLaunchAtLoginMenuToggleAndStates() {
        final class MockLaunchAtLogin: LaunchAtLoginControlling {
            var isSupportedInCurrentRuntime = true
            var status: LaunchAtLoginStatus = .notRegistered
            var registerCalls = 0
            var unregisterCalls = 0
            var openSettingsCalls = 0
            var nextError: Error?
            var statusAfterRegister: LaunchAtLoginStatus = .enabled

            func register() throws {
                registerCalls += 1
                if let err = nextError { throw err }
                status = statusAfterRegister
            }

            func unregister() throws {
                unregisterCalls += 1
                if let err = nextError { throw err }
                status = .notRegistered
            }

            func openSystemSettings() {
                openSettingsCalls += 1
            }
        }

        _ = NSApplication.shared
        let delegate = AlmaSnapAppDelegate()
        let mock = MockLaunchAtLogin()
        delegate.launchAtLogin = mock

        var alerts: [(String, String)] = []
        delegate.alertHandlerForTesting = { title, msg in
            alerts.append((title, msg))
        }

        let menu = NSMenu()
        delegate.attachMenuForTesting(menu)

        func launchMenuItem() -> NSMenuItem? {
            menu.items.first { $0.action == #selector(AlmaSnapAppDelegate.toggleLaunchAtLogin) }
        }

        // Initial: notRegistered -> off
        XCTAssertEqual(launchMenuItem()?.title, "登录时自动启动")
        XCTAssertEqual(launchMenuItem()?.state, .off)

        // Toggle on -> calls register() and reflects .on
        delegate.toggleLaunchAtLogin()
        XCTAssertEqual(mock.registerCalls, 1)
        XCTAssertEqual(mock.unregisterCalls, 0)
        XCTAssertEqual(launchMenuItem()?.state, .on)

        // Toggle off -> calls unregister() and reflects .off
        delegate.toggleLaunchAtLogin()
        XCTAssertEqual(mock.unregisterCalls, 1)
        XCTAssertEqual(launchMenuItem()?.state, .off)

        // Requires approval -> shows .mixed and opens System Settings Login Items
        mock.statusAfterRegister = .requiresApproval
        delegate.toggleLaunchAtLogin()
        XCTAssertEqual(mock.openSettingsCalls, 1)
        XCTAssertEqual(launchMenuItem()?.state, .mixed)
        XCTAssertTrue(launchMenuItem()?.title.contains("系统设置") == true)

        // Error during register/unregister surfaces an alert without crashing
        mock.status = .notRegistered
        mock.nextError = NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "模拟权限拒绝"])
        delegate.toggleLaunchAtLogin()
        XCTAssertEqual(alerts.count, 1)
        XCTAssertTrue(alerts[0].1.contains("模拟权限拒绝"))

        // Unsupported runtime (non-.app CLI binary) alerts instead of registering
        mock.nextError = nil
        mock.isSupportedInCurrentRuntime = false
        let prevRegisterCalls = mock.registerCalls
        delegate.toggleLaunchAtLogin()
        XCTAssertEqual(mock.registerCalls, prevRegisterCalls)
        XCTAssertEqual(alerts.count, 2)
        XCTAssertTrue(alerts[1].1.contains("AlmaSnap.app"))
    }

    @MainActor
    func testMainMenuIncludesStandardEditActionsForTextEditing() {
        _ = NSApplication.shared
        let delegate = AlmaSnapAppDelegate()
        delegate.setupMainMenu()

        let items = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        let keysAndActions = Set(items.compactMap { item -> String? in
            guard let action = item.action else { return nil }
            return "\(item.keyEquivalent):\(NSStringFromSelector(action))"
        })

        XCTAssertTrue(keysAndActions.contains("c:copy:"))
        XCTAssertTrue(keysAndActions.contains("v:paste:"))
        XCTAssertTrue(keysAndActions.contains("x:cut:"))
        XCTAssertTrue(keysAndActions.contains("a:selectAll:"))
        XCTAssertTrue(keysAndActions.contains("z:undo:"))
        XCTAssertTrue(keysAndActions.contains("z:redo:"))
    }

    @MainActor
    func testShortcutRecordingTemporarilySuspendsAndRestoresCarbonHotKeys() {
        _ = NSApplication.shared
        let delegate = AlmaSnapAppDelegate()
        let menu = NSMenu()
        delegate.attachMenuForTesting(menu)

        // Use unlikely F18/F19/F20 combinations so local system shortcuts do not interfere with registration.
        let settings = TriggerSettings(
            doubleTapKey: .off,
            regionHotKey: HotKeyCombo(keyCode: 80, modifiers: HotKeyModifiers.optionShiftCommand),
            fullScreenHotKey: HotKeyCombo(keyCode: 90, modifiers: HotKeyModifiers.optionShiftCommand),
            pinClipboardHotKey: HotKeyCombo(keyCode: 79, modifiers: HotKeyModifiers.optionShiftCommand)
        )
        delegate.applyTriggerSettingsForTesting(settings)
        XCTAssertTrue(delegate.hasRegisteredRegionHotKeyForTesting)
        XCTAssertTrue(delegate.hasRegisteredFullScreenHotKeyForTesting)
        XCTAssertTrue(delegate.hasRegisteredPinClipboardHotKeyForTesting)

        delegate.setShortcutRecording(true)
        XCTAssertFalse(delegate.hasRegisteredRegionHotKeyForTesting)
        XCTAssertFalse(delegate.hasRegisteredFullScreenHotKeyForTesting)
        XCTAssertFalse(delegate.hasRegisteredPinClipboardHotKeyForTesting)
        XCTAssertFalse(
            menu.items.contains { $0.title.contains("注册失败") },
            "Suspending hotkeys during recording must not show a false registration failure warning"
        )

        delegate.setShortcutRecording(false)
        XCTAssertTrue(delegate.hasRegisteredRegionHotKeyForTesting)
        XCTAssertTrue(delegate.hasRegisteredFullScreenHotKeyForTesting)
        XCTAssertTrue(delegate.hasRegisteredPinClipboardHotKeyForTesting)

        // Clean up registered test hotkeys
        delegate.applyTriggerSettingsForTesting(
            TriggerSettings(doubleTapKey: .off, regionHotKey: nil, fullScreenHotKey: nil, pinClipboardHotKey: nil)
        )
    }

    @MainActor
    func testSingleLetterToolShortcutsIgnoredBeforeSelectionLocked() throws {
        _ = NSApplication.shared
        let controller = OverlayController.shared
        controller.finish()
        defer { controller.finish() }

        let img = makeTopRedBottomBlueImage(width: 200, height: 200)
        let display = DisplayInfo(
            displayID: 1,
            frameCG: CGRect(x: 0, y: 0, width: 200, height: 200),
            pixelWidth: 200,
            pixelHeight: 200,
            scale: 1,
            image: img
        )
        controller.present(displays: [display])
        XCTAssertEqual(controller.state, .selecting)
        guard let view = controller.currentActiveView else {
            return XCTFail("Expected active view")
        }

        let keyR = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "r",
            charactersIgnoringModifiers: "r",
            isARepeat: false,
            keyCode: 15
        ))
        XCTAssertFalse(controller.handleKey(keyR), "Tool shortcuts should not trigger before selection is locked")
        XCTAssertNil(view.currentTool)

        // After locking selection, 'r' activates rect tool as expected.
        view.handleMouseDown(at: CGPoint(x: 20, y: 20))
        view.handleMouseDragged(to: CGPoint(x: 120, y: 120))
        view.handleMouseUp(at: CGPoint(x: 120, y: 120))
        XCTAssertEqual(controller.state, .locked)
        XCTAssertEqual(view.currentTool, ToolbarView.loadLastShapeTool())

        XCTAssertTrue(controller.handleKey(keyR))
        if ToolbarView.loadLastShapeTool() == .rect {
            XCTAssertNil(view.currentTool, "Pressing R again should toggle the default rect tool off")
        } else {
            XCTAssertEqual(view.currentTool, .rect)
        }
    }

    @MainActor
    func testCopyColorShortcutCopiesCurrentPixelHexAndKeepsOverlayOpen() throws {
        _ = NSApplication.shared
        let controller = OverlayController.shared
        controller.finish()
        defer { controller.finish() }
        controller.overlayShortcutSettingsOverride = .defaults

        let img = makeTopRedBottomBlueImage(width: 200, height: 200)
        let display = DisplayInfo(
            displayID: 1,
            frameCG: CGRect(x: 0, y: 0, width: 200, height: 200),
            pixelWidth: 200,
            pixelHeight: 200,
            scale: 1,
            image: img
        )
        controller.present(displays: [display])
        XCTAssertEqual(controller.state, .selecting)
        guard let view = controller.currentActiveView else {
            return XCTFail("Expected active view")
        }
        view.handleMouseMoved(to: CGPoint(x: 10, y: 10))
        XCTAssertEqual(view.currentPointerHexColor(), "#FF0000")

        let previous = NSPasteboard.general.string(forType: .string)
        defer {
            NSPasteboard.general.clearContents()
            if let previous {
                NSPasteboard.general.setString(previous, forType: .string)
            }
        }

        let keyS = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "s",
            charactersIgnoringModifiers: "s",
            isARepeat: false,
            keyCode: 1
        ))
        XCTAssertTrue(controller.handleKey(keyS))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "#FF0000")
        XCTAssertEqual(controller.state, .selecting, "Copying a pixel color must keep the capture overlay open")
    }

    @MainActor
    func testPinFromPasteboardPinsImageOrTextAndExposesMenuItem() throws {
        _ = NSApplication.shared
        let delegate = AlmaSnapAppDelegate()
        let menu = NSMenu()
        delegate.attachMenuForTesting(menu)

        XCTAssertTrue(
            menu.items.contains { $0.title.hasPrefix("从剪贴板贴图") && $0.action == #selector(AlmaSnapAppDelegate.pinFromClipboard) },
            "Status menu should expose the manual '从剪贴板贴图' entry"
        )

        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        // Text-only pasteboard -> pin the clipboard text
        pb.clearContents()
        pb.setString("plain text", forType: .string)
        let textPinned = try XCTUnwrap(delegate.pinFromPasteboard(pb, beepOnEmpty: false))
        defer { textPinned.close() }
        XCTAssertTrue(textPinned.isVisible)
        let textPinnedAgain = try XCTUnwrap(delegate.pinFromPasteboard(pb, beepOnEmpty: false))
        defer { textPinnedAgain.close() }
        XCTAssertEqual(
            textPinnedAgain.pinnedTextForTesting,
            "plain text",
            "After history is exhausted, the next pin should show the newest copy again"
        )
        textPinned.copyImage()
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "plain text")

        // Image pasteboard -> pins into a floating PinWindowController
        let img = makeTopRedBottomBlueImage(width: 160, height: 120)
        let png = try XCTUnwrap(ExportService.pngData(img))
        pb.clearContents()
        pb.setData(png, forType: .png)

        let pinned = try XCTUnwrap(delegate.pinFromPasteboard(pb, beepOnEmpty: false))
        defer { pinned.close() }
        XCTAssertTrue(pinned.isVisible)
        XCTAssertFalse(pinned.isClosed)

        OverlayController.shared.rememberCapturePlacement(
            rectCG: CGRect(x: 140, y: 90, width: 80, height: 60),
            pixelWidth: 160,
            pixelHeight: 120
        )
        pb.clearContents()
        pb.setData(png, forType: .png)
        let placed = try XCTUnwrap(delegate.pinFromPasteboard(pb, beepOnEmpty: false))
        defer { placed.close() }
        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.main?.frame.height
            ?? 900
        let placedID = try XCTUnwrap(placed.windowID)
        let placedRect = try XCTUnwrap(PinWindowController.activeImageRectsCG(primaryHeight: primaryHeight)[placedID])
        XCTAssertEqual(placedRect.origin.x, 140, accuracy: 2)
        XCTAssertEqual(placedRect.origin.y, 90, accuracy: 2)
    }

    @MainActor
    func testPinFromPasteboardWalksClipboardHistoryNewestFirst() throws {
        _ = NSApplication.shared
        let delegate = AlmaSnapAppDelegate()
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        let image1 = makeTopRedBottomBlueImage(width: 80, height: 60)
        let image2 = makeTopRedBottomBlueImage(width: 120, height: 90)
        let png1 = try XCTUnwrap(ExportService.pngData(image1))
        let png2 = try XCTUnwrap(ExportService.pngData(image2))

        pb.clearContents()
        pb.setData(png1, forType: .png)
        delegate.recordClipboardPinHistory(pb)

        pb.clearContents()
        pb.setData(png2, forType: .png)
        delegate.recordClipboardPinHistory(pb)

        pb.clearContents()
        pb.setString("third copy text", forType: .string)
        delegate.recordClipboardPinHistory(pb)

        let textPin = try XCTUnwrap(delegate.pinFromPasteboard(pb, beepOnEmpty: false))
        defer { textPin.close() }
        XCTAssertEqual(textPin.pinnedTextForTesting, "third copy text")

        let image2Pin = try XCTUnwrap(delegate.pinFromPasteboard(pb, beepOnEmpty: false))
        defer { image2Pin.close() }
        XCTAssertNil(image2Pin.pinnedTextForTesting)
        XCTAssertEqual(image2Pin.pinnedPixelSizeForTesting.width, 120)
        XCTAssertEqual(image2Pin.pinnedPixelSizeForTesting.height, 90)

        let image1Pin = try XCTUnwrap(delegate.pinFromPasteboard(pb, beepOnEmpty: false))
        defer { image1Pin.close() }
        XCTAssertNil(image1Pin.pinnedTextForTesting)
        XCTAssertEqual(image1Pin.pinnedPixelSizeForTesting.width, 80)
        XCTAssertEqual(image1Pin.pinnedPixelSizeForTesting.height, 60)

        let newestAgain = try XCTUnwrap(delegate.pinFromPasteboard(pb, beepOnEmpty: false))
        defer { newestAgain.close() }
        XCTAssertEqual(
            newestAgain.pinnedTextForTesting,
            "third copy text",
            "After the oldest copy, the next pin should show the newest copy"
        )

        let newestOnly = try XCTUnwrap(delegate.pinFromPasteboard(pb, beepOnEmpty: false))
        defer { newestOnly.close() }
        XCTAssertEqual(
            newestOnly.pinnedTextForTesting,
            "third copy text",
            "After one full history walk, later pins should stay on the newest copy"
        )
    }

    @MainActor
    func testOverlayFocusRestoreIgnoresNonKeyStatusBarAndPinWindows() {
        _ = NSApplication.shared

        final class NonKeyVisibleWindow: NSWindow {
            override var canBecomeKey: Bool { false }
            override var canBecomeMain: Bool { false }
        }

        // Simulate macOS's always-visible NSStatusBarWindow (isVisible == true, canBecomeKey == false).
        let statusBarLike = NonKeyVisibleWindow(
            contentRect: NSRect(x: 0, y: 0, width: 24, height: 24),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        statusBarLike.isReleasedWhenClosed = false
        statusBarLike.orderFront(nil)
        defer { statusBarLike.close() }
        XCTAssertTrue(statusBarLike.isVisible)
        XCTAssertFalse(statusBarLike.canBecomeKey)

        let pinPanel = PinPanel(
            contentRect: NSRect(x: 20, y: 20, width: 80, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        pinPanel.isReleasedWhenClosed = false
        pinPanel.orderFront(nil)
        defer { pinPanel.close() }
        XCTAssertTrue(pinPanel.isVisible)

        XCTAssertTrue(
            OverlayController.shouldRestorePreviousAppFocus(windows: [statusBarLike, pinPanel]),
            "Visible non-key system windows (NSStatusBarWindow) and PinPanels must not block returning focus to the previous app"
        )

        // A visible key-capable app window (such as Settings or OCR) must keep focus inside AlmaSnap.
        let keyCapableWindow = NSWindow(
            contentRect: NSRect(x: 40, y: 40, width: 200, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        keyCapableWindow.isReleasedWhenClosed = false
        keyCapableWindow.orderFront(nil)
        defer { keyCapableWindow.close() }
        XCTAssertTrue(keyCapableWindow.isVisible)
        XCTAssertTrue(keyCapableWindow.canBecomeKey)

        XCTAssertFalse(
            OverlayController.shouldRestorePreviousAppFocus(windows: [statusBarLike, pinPanel, keyCapableWindow]),
            "A visible key-capable app window should prevent stealing focus away from AlmaSnap"
        )

        keyCapableWindow.orderOut(nil)
        XCTAssertTrue(
            OverlayController.shouldRestorePreviousAppFocus(windows: [statusBarLike, pinPanel, keyCapableWindow]),
            "Hidden key-capable windows must not block returning focus to the previous app"
        )
    }
}
