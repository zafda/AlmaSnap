import XCTest
import CoreGraphics
import AppKit
import UniformTypeIdentifiers
@testable import AlmaSnapCore

final class ExportAndOCRTests: XCTestCase {
    func makeImage(width: Int = 10, height: Int = 10) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    func testPNGData() {
        let d = ExportService.pngData(makeImage())
        XCTAssertNotNil(d)
        XCTAssertGreaterThan(d!.count, 10)
        XCTAssertEqual(Array(d!.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    func testTimestampFilename() {
        let f = ExportService.timestampedFilename()
        XCTAssertTrue(f.hasPrefix("AlmaSnap_"))
        XCTAssertTrue(f.hasSuffix(".png"))
    }

    func testTimestampFilenameIncludesMillisecondsAndRetinaScale() {
        let d1 = Date(timeIntervalSince1970: 1_700_000_000.123)
        let d2 = Date(timeIntervalSince1970: 1_700_000_000.456)
        let f1x = ExportService.timestampedFilename(date: d1, scale: 1)
        let f2x = ExportService.timestampedFilename(date: d1, scale: 2)
        let f2xNext = ExportService.timestampedFilename(date: d2, scale: 2)
        let fJpg = ExportService.timestampedFilename(date: d1, scale: 2, format: .jpeg)

        XCTAssertFalse(f1x.contains("@2x"))
        XCTAssertTrue(f2x.hasSuffix("@2x.png"))
        XCTAssertNotEqual(f2x, f2xNext, "Millisecond timestamps should distinguish sub-second captures")
        XCTAssertTrue(fJpg.hasSuffix("@2x.jpg"))
    }

    func testDefaultSaveDirectoryIsDesktopNotCacheSubfolder() {
        XCTAssertEqual(
            ExportService.defaultSaveDirectory.standardizedFileURL,
            ExportService.desktopDirectory.standardizedFileURL
        )
        XCTAssertNotEqual(ExportService.defaultSaveDirectory.lastPathComponent, "AlmaSnap")
    }

    func testMakeSavePanelDefaultsAndFormatSwitching() {
        _ = NSApplication.shared
        let tmpDir = FileManager.default.temporaryDirectory
        let initialName = "AlmaSnap_2026-12-18_103527_824@2x.png"
        let (panel, accessory) = ExportService.makeSavePanel(defaultFilename: initialName, directory: tmpDir)

        XCTAssertEqual(panel.directoryURL?.standardizedFileURL, tmpDir.standardizedFileURL)
        XCTAssertEqual(panel.nameFieldStringValue, initialName)
        XCTAssertEqual(panel.allowedContentTypes, [.png])
        XCTAssertTrue(panel.canCreateDirectories)
        XCTAssertFalse(panel.isExtensionHidden)
        XCTAssertFalse(panel.allowsOtherFileTypes)
        XCTAssertEqual(panel.level, .modalPanel)
        XCTAssertEqual(accessory.selectedFormat, .png)

        accessory.selectFormat(.jpeg)
        XCTAssertEqual(accessory.selectedFormat, .jpeg)
        XCTAssertEqual(panel.allowedContentTypes, [.jpeg])
        XCTAssertEqual(panel.nameFieldStringValue, "AlmaSnap_2026-12-18_103527_824@2x.jpg")

        accessory.selectFormat(.png)
        XCTAssertEqual(accessory.selectedFormat, .png)
        XCTAssertEqual(panel.allowedContentTypes, [.png])
        XCTAssertEqual(panel.nameFieldStringValue, initialName)
    }

    func testSaveImageWithPanelWritesChosenDirectoryRemembersItAndHandlesCancel() throws {
        let suiteName = "AlmaSnap.ExportTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let customDir = FileManager.default.temporaryDirectory.appendingPathComponent("almasnap_chosen_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: customDir) }

        let img = makeImage(width: 24, height: 18)

        // 1. Cancel: starts on Desktop, writes nothing, does not remember a custom directory.
        var observedDir: URL?
        var observedName: String?
        let cancelled = try ExportService.saveImageWithPanel(img, scale: 2, defaults: defaults) { dir, name in
            observedDir = dir
            observedName = name
            return nil
        }
        XCTAssertNil(cancelled)
        XCTAssertEqual(observedDir?.standardizedFileURL, ExportService.desktopDirectory.standardizedFileURL)
        XCTAssertTrue(observedName?.hasSuffix("@2x.png") == true)
        XCTAssertEqual(
            ExportService.preferredSaveDirectory(defaults: defaults).standardizedFileURL,
            ExportService.desktopDirectory.standardizedFileURL
        )

        // 2. Confirm PNG into customDir -> writes valid PNG and remembers customDir.
        let pngDest = customDir.appendingPathComponent("custom_shot.png")
        let savedPNG = try ExportService.saveImageWithPanel(img, scale: 2, defaults: defaults) { _, _ in
            SaveDestination(url: pngDest, format: .png)
        }
        XCTAssertEqual(savedPNG?.standardizedFileURL, pngDest.standardizedFileURL)
        let pngBytes = try Data(contentsOf: pngDest)
        XCTAssertEqual(Array(pngBytes.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        XCTAssertEqual(
            ExportService.preferredSaveDirectory(defaults: defaults).standardizedFileURL,
            customDir.standardizedFileURL
        )

        // 3. Subsequent save defaults to remembered customDir and supports JPEG format.
        var secondDir: URL?
        let jpgDest = customDir.appendingPathComponent("custom_shot.jpg")
        let savedJPG = try ExportService.saveImageWithPanel(img, scale: 2, defaults: defaults) { dir, _ in
            secondDir = dir
            return SaveDestination(url: jpgDest, format: .jpeg)
        }
        XCTAssertEqual(secondDir?.standardizedFileURL, customDir.standardizedFileURL)
        XCTAssertEqual(savedJPG?.standardizedFileURL, jpgDest.standardizedFileURL)
        let jpgBytes = try Data(contentsOf: jpgDest)
        XCTAssertEqual(Array(jpgBytes.prefix(3)), [0xFF, 0xD8, 0xFF])

        // 4. Deleting remembered directory gracefully falls back to Desktop.
        try FileManager.default.removeItem(at: customDir)
        XCTAssertEqual(
            ExportService.preferredSaveDirectory(defaults: defaults).standardizedFileURL,
            ExportService.desktopDirectory.standardizedFileURL
        )
    }

    func testSavePNGAndCollisionSuffix() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("almasnap_test_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let url1 = try ExportService.savePNGThrowing(makeImage(), directory: dir, date: fixedDate)
        let url2 = try ExportService.savePNGThrowing(makeImage(), directory: dir, date: fixedDate)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url2.path))
        XCTAssertNotEqual(url1.lastPathComponent, url2.lastPathComponent)
        XCTAssertTrue(url2.lastPathComponent.hasSuffix("_2.png"))
    }

    func testOCR() throws {
        let w = 600, h = 200
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let base = ctx.makeImage()!
        let out = AnnotationRenderer.render(base: base, annotations: [.text(string: "Hello World", origin: CGPoint(x: 40, y: 60), color: .black, fontSize: 48)])
        let text = try OCRService.recognizedText(from: out)
        XCTAssertTrue(text.lowercased().contains("hello"), "OCR got: \(text)")
    }

    func testDownsample() {
        let big = CGContext(data: nil, width: 4000, height: 2000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let small = OCRService.downsample(big, maxSide: 2000)
        XCTAssertEqual(small.width, 2000)
        XCTAssertEqual(small.height, 1000)
    }

    func testCopyToPasteboardProvidesEagerPNGAndLazyTIFF() {
        let img = makeImage(width: 24, height: 16)
        ExportService.copyToPasteboard(img)

        let pb = NSPasteboard.general
        let png = pb.data(forType: .png)
        XCTAssertNotNil(png, "Pasteboard should eagerly provide PNG data")
        XCTAssertEqual(Array((png ?? Data()).prefix(4)), [0x89, 0x50, 0x4E, 0x47])

        let tiff = pb.data(forType: .tiff)
        XCTAssertNotNil(tiff, "Pasteboard should lazily materialize TIFF data when requested")
        XCTAssertGreaterThan(tiff?.count ?? 0, 100)
    }

    func testReadImageFromPasteboardHandlesImagesFileURLsAndRejectsTextOrNonImageFiles() throws {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        // 1. Empty pasteboard -> nil
        pb.clearContents()
        XCTAssertNil(ExportService.readImageFromPasteboard(pb))

        // 2. Plain text only -> nil (images only)
        pb.clearContents()
        pb.setString("hello clipboard text", forType: .string)
        XCTAssertNil(ExportService.readImageFromPasteboard(pb))

        // 3. Direct PNG image data -> decoded with exact pixel dimensions
        let pngBytes = try XCTUnwrap(ExportService.pngData(makeImage(width: 64, height: 32)))
        pb.clearContents()
        pb.setData(pngBytes, forType: .png)
        let fromPNG = ExportService.readImageFromPasteboard(pb)
        XCTAssertEqual(fromPNG?.width, 64)
        XCTAssertEqual(fromPNG?.height, 32)

        // 4. Direct TIFF image data -> decoded with exact pixel dimensions
        let tiffBytes = try XCTUnwrap(ExportService.tiffData(makeImage(width: 48, height: 24)))
        pb.clearContents()
        pb.setData(tiffBytes, forType: .tiff)
        let fromTIFF = ExportService.readImageFromPasteboard(pb)
        XCTAssertEqual(fromTIFF?.width, 48)
        XCTAssertEqual(fromTIFF?.height, 24)

        // 5. Finder-style copied image file URL alongside a tiny Finder icon TIFF -> loads full-res file, not icon
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("almasnap_pb_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let imageFileURL = tmpDir.appendingPathComponent("photo.png")
        let fullResPNG = try XCTUnwrap(ExportService.pngData(makeImage(width: 120, height: 80)))
        try fullResPNG.write(to: imageFileURL)
        let tinyIconTIFF = try XCTUnwrap(ExportService.tiffData(makeImage(width: 16, height: 16)))

        let imgFileItem = NSPasteboardItem()
        imgFileItem.setString(imageFileURL.absoluteString, forType: .fileURL)
        imgFileItem.setData(tinyIconTIFF, forType: .tiff)
        pb.clearContents()
        pb.writeObjects([imgFileItem])
        let fromFileURL = ExportService.readImageFromPasteboard(pb)
        XCTAssertEqual(fromFileURL?.width, 120)
        XCTAssertEqual(fromFileURL?.height, 80)

        // 6. Finder-style copied non-image file (.txt) with Finder icon TIFF -> must return nil (never pin file icon)
        let txtFileURL = tmpDir.appendingPathComponent("notes.txt")
        try Data("just text".utf8).write(to: txtFileURL)
        let txtFileItem = NSPasteboardItem()
        txtFileItem.setString(txtFileURL.absoluteString, forType: .fileURL)
        txtFileItem.setData(tinyIconTIFF, forType: .tiff)
        pb.clearContents()
        pb.writeObjects([txtFileItem])
        XCTAssertNil(ExportService.readImageFromPasteboard(pb))
    }

    func testClipboardTextCanBeReadAndRenderedForPinning() throws {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }

        pb.clearContents()
        XCTAssertNil(ExportService.readTextFromPasteboard(pb))

        pb.setString("   \n", forType: .string)
        XCTAssertNil(ExportService.readTextFromPasteboard(pb))

        pb.clearContents()
        pb.setString("贴图文字\n第二行", forType: .string)
        XCTAssertEqual(ExportService.readTextFromPasteboard(pb), "贴图文字\n第二行")

        let rendered = try XCTUnwrap(ExportService.imageFromPinnedText("贴图文字\n第二行", scale: 2))
        XCTAssertGreaterThan(rendered.width, 80)
        XCTAssertGreaterThan(rendered.height, 40)
    }

    func testClipboardPinHistoryWalksNewestFirstAndKeepsCursorOnUnchangedPasteboard() throws {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        let history = ClipboardPinHistory()

        pb.clearContents()
        pb.setString("图一占位", forType: .string)
        XCTAssertTrue(history.observe(pb))

        pb.clearContents()
        pb.setString("图二占位", forType: .string)
        XCTAssertTrue(history.observe(pb))

        pb.clearContents()
        pb.setString("第三次文字", forType: .string)
        XCTAssertTrue(history.observe(pb))
        XCTAssertFalse(history.observe(pb), "Unchanged pasteboard must not reset the history walk")

        XCTAssertEqual(history.popNext(), ClipboardPinItem(kind: .text("第三次文字")))
        XCTAssertEqual(history.popNext(), ClipboardPinItem(kind: .text("图二占位")))
        XCTAssertEqual(history.popNext(), ClipboardPinItem(kind: .text("图一占位")))
        XCTAssertEqual(
            history.popNext(),
            ClipboardPinItem(kind: .text("第三次文字")),
            "After history is exhausted, later pins should stay on the newest copy"
        )
        XCTAssertEqual(
            history.popNext(),
            ClipboardPinItem(kind: .text("第三次文字")),
            "History must not cycle back through older copies after one full walk"
        )

        pb.clearContents()
        pb.setString("第四次文字", forType: .string)
        XCTAssertTrue(history.observe(pb))
        XCTAssertEqual(history.items.count, ClipboardPinHistory.capacity)
        XCTAssertEqual(history.popNext(), ClipboardPinItem(kind: .text("第四次文字")))
        XCTAssertEqual(history.popNext(), ClipboardPinItem(kind: .text("第三次文字")))
        XCTAssertEqual(history.popNext(), ClipboardPinItem(kind: .text("图二占位")))
        XCTAssertEqual(
            history.popNext(),
            ClipboardPinItem(kind: .text("第四次文字")),
            "A fourth copy should drop the oldest record and keep only the latest three"
        )
    }

    func testIsolatedOCRWorkerSubprocess() throws {
        // Locate the compiled AlmaSnap executable beside the test bundle (swift build outputs both in the same bin dir).
        let testBundleDir = Bundle(for: ExportAndOCRTests.self).bundleURL.deletingLastPathComponent()
        let workerURL = testBundleDir.appendingPathComponent("AlmaSnap")
        guard FileManager.default.isExecutableFile(atPath: workerURL.path) else {
            throw XCTSkip("AlmaSnap executable not found at \(workerURL.path)")
        }

        let w = 640, h = 200
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(colorSpace: cs, components: [1, 1, 1, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let base = ctx.makeImage()!
        let out = AnnotationRenderer.render(base: base, annotations: [
            .text(string: "AlmaSnap Worker", origin: CGPoint(x: 40, y: 60), color: .black, fontSize: 48)
        ])

        let lines = try OCRService.recognizeIsolated(image: out, workerExecutableURL: workerURL)
        let joined = lines.map(\.text).joined(separator: " ").lowercased()
        XCTAssertTrue(joined.contains("almasnap") || joined.contains("worker"), "Isolated worker OCR got: \(joined)")
    }
}
