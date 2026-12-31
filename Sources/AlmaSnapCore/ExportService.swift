import Foundation
import CoreGraphics
import ImageIO
import AppKit
import UniformTypeIdentifiers

public enum ExportError: Error, LocalizedError {
    case encodingFailed
    case writeFailed(Error)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed: return "无法将截图编码为图片。"
        case .writeFailed(let e): return "保存截图失败：\(e.localizedDescription)"
        }
    }
}

public enum SaveImageFormat: String, CaseIterable, Equatable {
    case png
    case jpeg

    public var displayName: String {
        switch self {
        case .png: return "PNG (*.png)"
        case .jpeg: return "JPEG (*.jpg)"
        }
    }

    public var contentType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        }
    }

    public static func from(url: URL) -> SaveImageFormat {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg":
            return .jpeg
        default:
            return .png
        }
    }
}

public struct SaveDestination: Equatable {
    public let url: URL
    public let format: SaveImageFormat

    public init(url: URL, format: SaveImageFormat? = nil) {
        self.url = url
        self.format = format ?? SaveImageFormat.from(url: url)
    }
}

/// Native format picker accessory view embedded in `NSSavePanel` (matching its `PNG (*.png)` selector).
public final class SaveFormatAccessoryView: NSView {
    private weak var panel: NSSavePanel?
    public let popUpButton: NSPopUpButton
    public private(set) var selectedFormat: SaveImageFormat

    public init(panel: NSSavePanel, initialFormat: SaveImageFormat = .png) {
        self.panel = panel
        self.selectedFormat = initialFormat
        self.popUpButton = NSPopUpButton(frame: .zero, pullsDown: false)
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: 36))

        let label = NSTextField(labelWithString: "格式：")
        label.font = .systemFont(ofSize: NSFont.systemFontSize)
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false

        for fmt in SaveImageFormat.allCases {
            popUpButton.addItem(withTitle: fmt.displayName)
        }
        if let idx = SaveImageFormat.allCases.firstIndex(of: initialFormat) {
            popUpButton.selectItem(at: idx)
        }
        popUpButton.target = self
        popUpButton.action = #selector(formatChanged(_:))
        popUpButton.translatesAutoresizingMaskIntoConstraints = false

        addSubview(label)
        addSubview(popUpButton)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            popUpButton.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            popUpButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            popUpButton.centerXAnchor.constraint(equalTo: centerXAnchor, constant: 20),
            popUpButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            popUpButton.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            heightAnchor.constraint(equalToConstant: 36)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func selectFormat(_ format: SaveImageFormat) {
        selectedFormat = format
        if let idx = SaveImageFormat.allCases.firstIndex(of: format) {
            popUpButton.selectItem(at: idx)
        }
        guard let panel else { return }
        panel.allowedContentTypes = [format.contentType]
        let currentName = panel.nameFieldStringValue
        if !currentName.isEmpty {
            panel.nameFieldStringValue = Self.replacingImageExtension(in: currentName, with: format.fileExtension)
        }
    }

    @objc private func formatChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard idx >= 0, idx < SaveImageFormat.allCases.count else { return }
        selectFormat(SaveImageFormat.allCases[idx])
    }

    static func replacingImageExtension(in filename: String, with newExtension: String) -> String {
        let lower = filename.lowercased()
        for ext in [".png", ".jpg", ".jpeg"] {
            if lower.hasSuffix(ext) {
                return String(filename.dropLast(ext.count)) + ".\(newExtension)"
            }
        }
        return "\(filename).\(newExtension)"
    }
}

/// Lazily supplies uncompressed TIFF data to legacy pasting apps from compressed PNG bytes,
/// avoiding synchronous 30–60 MB TIFF encoding and retaining zero raw CGImage bitmaps while idle.
private final class PasteboardLazyTIFFProvider: NSObject, NSPasteboardItemDataProvider {
    private let pngData: Data
    private let onFinished: (PasteboardLazyTIFFProvider) -> Void

    init(pngData: Data, onFinished: @escaping (PasteboardLazyTIFFProvider) -> Void) {
        self.pngData = pngData
        self.onFinished = onFinished
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .tiff,
              let rep = NSBitmapImageRep(data: pngData),
              let tiff = rep.representation(using: .tiff, properties: [:]) else {
            return
        }
        item.setData(tiff, forType: .tiff)
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        onFinished(self)
    }
}

public enum ExportService {
    public typealias SavePanelPresenter = (_ directory: URL, _ defaultFilename: String) -> SaveDestination?

    private static let lastSaveDirectoryKey = "AlmaSnap.lastSaveDirectory"
    private static let formatterLock = NSLock()
    private static let tiffProviderLock = NSLock()
    private static var activeTIFFProvider: PasteboardLazyTIFFProvider?
    private static let filenameFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss_SSS"
        return f
    }()

    /// True while a native `NSSavePanel` modal dialog is currently presented.
    public private(set) static var isPresentingSavePanel = false

    /// Test hook: when non-nil, `saveImageWithPanel` uses this presenter unless a per-call presenter is provided.
    public static var savePanelPresenterOverride: SavePanelPresenter?

    public static func pngData(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
            let rep = NSBitmapImageRep(cgImage: image)
            return rep.representation(using: .png, properties: [:])
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            let rep = NSBitmapImageRep(cgImage: image)
            return rep.representation(using: .png, properties: [:])
        }
        return out as Data
    }

    public static func jpegData(_ image: CGImage, quality: CGFloat = 0.92) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            let rep = NSBitmapImageRep(cgImage: image)
            return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            let rep = NSBitmapImageRep(cgImage: image)
            return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
        }
        return out as Data
    }

    public static func encodedData(_ image: CGImage, format: SaveImageFormat) -> Data? {
        switch format {
        case .png:
            return pngData(image)
        case .jpeg:
            return jpegData(image)
        }
    }

    public static func tiffData(_ image: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .tiff, properties: [:])
    }

    /// Writes PNG eagerly (fast, compact, survives process exit) and promises TIFF lazily
    /// via `NSPasteboardItemDataProvider` so legacy apps still work without blocking the main
    /// thread or bloating `pboard` with a 50+ MB uncompressed TIFF on every copy.
    public static func copyToPasteboard(_ image: CGImage) {
        let pb = NSPasteboard.general
        pb.clearContents()

        guard let png = pngData(image) else {
            if let tiff = tiffData(image) {
                pb.setData(tiff, forType: .tiff)
            }
            return
        }

        let item = NSPasteboardItem()
        item.setData(png, forType: .png)

        let provider = PasteboardLazyTIFFProvider(pngData: png) { finishedProvider in
            tiffProviderLock.lock()
            if activeTIFFProvider === finishedProvider {
                activeTIFFProvider = nil
            }
            tiffProviderLock.unlock()
        }
        tiffProviderLock.lock()
        activeTIFFProvider = provider
        tiffProviderLock.unlock()

        item.setDataProvider(provider, forTypes: [.tiff])
        pb.writeObjects([item])
    }

    /// Reads an image from the pasteboard (images only; plain text and non-image files return `nil`).
    /// - Supports both Finder-copied image files (`public.file-url`) and in-memory image data
    ///   (PNG, JPEG, HEIC, WebP, GIF, TIFF, etc.), honoring EXIF orientation.
    /// - Avoids picking up Finder's low-resolution file icon TIFF when non-image files are copied.
    public static func readImageFromPasteboard(_ pasteboard: NSPasteboard = .general) -> CGImage? {
        // 1. If the pasteboard contains local file URLs (e.g. ⌘C in Finder), inspect them first
        //    so we load the full-resolution image file instead of Finder's icon TIFF, and reject
        //    non-image files (such as .txt or folders) rather than pinning their Finder icon.
        let fileURLOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: fileURLOptions) as? [URL],
           !urls.isEmpty {
            for url in urls where isImageFileURL(url) {
                if let image = decodeOrientedCGImage(fromFileURL: url) {
                    return image
                }
            }
            return nil
        }

        // 2. Otherwise inspect in-memory image representations, preferring PNG/JPEG/HEIC/WebP
        //    before TIFF (which also avoids triggering lazy TIFF providers unnecessarily).
        let preferredTypes: [NSPasteboard.PasteboardType] = [
            .png,
            NSPasteboard.PasteboardType(UTType.jpeg.identifier),
            NSPasteboard.PasteboardType(UTType.heic.identifier),
            NSPasteboard.PasteboardType(UTType.webP.identifier),
            NSPasteboard.PasteboardType(UTType.gif.identifier),
            .tiff
        ]

        for type in preferredTypes {
            if let data = pasteboard.data(forType: type),
               let image = decodeOrientedCGImage(from: data) {
                return image
            }
        }

        // 3. Fallback: any remaining pasteboard type conforming to public.image (e.g. BMP, ICO).
        for type in pasteboard.types ?? [] {
            guard !preferredTypes.contains(type),
                  let utType = UTType(type.rawValue),
                  utType.conforms(to: .image),
                  let data = pasteboard.data(forType: type),
                  let image = decodeOrientedCGImage(from: data) else {
                continue
            }
            return image
        }

        return nil
    }

    /// Decodes PNG or other encoded image bytes into a `CGImage`, honoring EXIF orientation.
    public static func imageFromEncodedData(_ data: Data) -> CGImage? {
        decodeOrientedCGImage(from: data)
    }

    /// Reads plain text from the pasteboard. Empty or whitespace-only strings return `nil`.
    public static func readTextFromPasteboard(_ pasteboard: NSPasteboard = .general) -> String? {
        guard let raw = pasteboard.string(forType: .string) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : raw
    }

    /// Renders clipboard text into a pin-ready bitmap with wrapping and padding.
    public static func imageFromPinnedText(_ text: String, scale: CGFloat) -> CGImage? {
        let resolvedScale = max(1, scale)
        let font = NSFont.systemFont(ofSize: 16, weight: .regular)
        let padding: CGFloat = 16
        let maxTextWidth: CGFloat = 388
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(calibratedWhite: 0.12, alpha: 1),
            .paragraphStyle: paragraph
        ]
        let attributed = NSAttributedString(string: text, attributes: attrs)
        let textBounds = attributed.boundingRect(
            with: NSSize(width: maxTextWidth, height: 2400),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let pointWidth = max(80, ceil(textBounds.width) + padding * 2)
        let pointHeight = max(40, ceil(textBounds.height) + padding * 2)
        let pixelWidth = max(1, Int((pointWidth * resolvedScale).rounded()))
        let pixelHeight = max(1, Int((pointHeight * resolvedScale).rounded()))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: pointWidth, height: pointHeight)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(calibratedWhite: 0.98, alpha: 1).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: pointWidth, height: pointHeight)).fill()
        attributed.draw(
            with: NSRect(x: padding, y: padding, width: pointWidth - padding * 2, height: pointHeight - padding * 2),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    private static func isImageFileURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
            return false
        }
        if let values = try? url.resourceValues(forKeys: [.contentTypeKey]),
           let contentType = values.contentType {
            return contentType.conforms(to: .image)
        }
        let ext = url.pathExtension
        guard !ext.isEmpty, let utType = UTType(filenameExtension: ext) else { return false }
        return utType.conforms(to: .image)
    }

    private static func decodeOrientedCGImage(fromFileURL url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return decodeOrientedCGImage(from: source)
    }

    private static func decodeOrientedCGImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return decodeOrientedCGImage(from: source)
    }

    private static func decodeOrientedCGImage(from source: CGImageSource) -> CGImage? {
        guard CGImageSourceGetCount(source) > 0 else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        if orientation != 1,
           let w = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
           let h = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
           max(w, h) > 0 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(w, h),
                kCGImageSourceShouldCacheImmediately: true
            ]
            if let transformed = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return transformed
            }
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// User's Desktop directory (default initial location in native Save panel).
    public static var desktopDirectory: URL {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop", isDirectory: true)
    }

    /// Default save directory: ~/Desktop (no automatic cache subfolder created).
    public static var defaultSaveDirectory: URL {
        desktopDirectory
    }

    /// Returns the last user-chosen save directory if it still exists, otherwise Desktop.
    public static func preferredSaveDirectory(defaults: UserDefaults = .standard) -> URL {
        if let path = defaults.string(forKey: lastSaveDirectoryKey), !path.isEmpty {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return desktopDirectory
    }

    /// Persist the directory chosen by the user in `NSSavePanel` for subsequent saves.
    public static func rememberSaveDirectory(_ directory: URL, defaults: UserDefaults = .standard) {
        defaults.set(directory.path, forKey: lastSaveDirectoryKey)
    }

    /// Default filename with millisecond timestamp and Retina `@2x` suffix.
    public static func timestampedFilename(
        date: Date = Date(),
        scale: CGFloat = 1,
        format: SaveImageFormat = .png
    ) -> String {
        formatterLock.lock()
        let stamp = filenameFormatter.string(from: date)
        formatterLock.unlock()
        let roundedScale = Int(scale.rounded())
        let scaleSuffix = roundedScale > 1 ? "@\(roundedScale)x" : ""
        return "AlmaSnap_\(stamp)\(scaleSuffix).\(format.fileExtension)"
    }

    /// Build a configured native `NSSavePanel` with format selector defaulting to `PNG (*.png)`.
    public static func makeSavePanel(
        defaultFilename: String,
        directory: URL,
        initialFormat: SaveImageFormat = .png
    ) -> (panel: NSSavePanel, accessory: SaveFormatAccessoryView) {
        let panel = NSSavePanel()
        panel.title = "保存截图"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowsOtherFileTypes = false
        panel.allowedContentTypes = [initialFormat.contentType]
        panel.directoryURL = directory
        panel.nameFieldStringValue = defaultFilename
        panel.level = .modalPanel
        panel.collectionBehavior.insert([.moveToActiveSpace, .fullScreenAuxiliary])

        let accessory = SaveFormatAccessoryView(panel: panel, initialFormat: initialFormat)
        panel.accessoryView = accessory
        return (panel, accessory)
    }

    /// Present the native macOS Save panel and return the user's chosen destination, or `nil` if cancelled.
    public static func presentSavePanel(directory: URL, defaultFilename: String) -> SaveDestination? {
        isPresentingSavePanel = true
        defer { isPresentingSavePanel = false }

        NSApp.activate(ignoringOtherApps: true)
        NSCursor.arrow.set()
        let (panel, accessory) = makeSavePanel(defaultFilename: defaultFilename, directory: directory)
        let response = panel.runModal()
        guard response == .OK, let url = panel.url else {
            return nil
        }
        return SaveDestination(url: url, format: accessory.selectedFormat)
    }

    /// Write an encoded image atomically to an explicit user-chosen URL.
    @discardableResult
    public static func writeImageThrowing(
        _ image: CGImage,
        to url: URL,
        format: SaveImageFormat? = nil
    ) throws -> URL {
        let resolvedFormat = format ?? SaveImageFormat.from(url: url)
        guard let data = encodedData(image, format: resolvedFormat) else {
            throw ExportError.encodingFailed
        }
        let parent = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            throw ExportError.writeFailed(error)
        }
    }

    /// Present the native Save dialog to let the user choose directory/filename/format without rendering yet.
    public static func chooseSaveDestination(
        scale: CGFloat = 1,
        date: Date = Date(),
        defaults: UserDefaults = .standard,
        presenter: SavePanelPresenter? = nil
    ) -> SaveDestination? {
        let initialDirectory = preferredSaveDirectory(defaults: defaults)
        let defaultName = timestampedFilename(date: date, scale: scale, format: .png)
        let runPresenter = presenter ?? savePanelPresenterOverride ?? { dir, name in
            presentSavePanel(directory: dir, defaultFilename: name)
        }
        return runPresenter(initialDirectory, defaultName)
    }

    /// Present the native Save dialog to let the user choose directory/filename/format, then write the image.
    /// Returns the saved file URL, or `nil` if the user cancelled.
    @discardableResult
    public static func saveImageWithPanel(
        _ image: CGImage,
        scale: CGFloat = 1,
        date: Date = Date(),
        defaults: UserDefaults = .standard,
        presenter: SavePanelPresenter? = nil
    ) throws -> URL? {
        guard let destination = chooseSaveDestination(scale: scale, date: date, defaults: defaults, presenter: presenter) else {
            return nil
        }
        let savedURL = try writeImageThrowing(image, to: destination.url, format: destination.format)
        rememberSaveDirectory(savedURL.deletingLastPathComponent(), defaults: defaults)
        return savedURL
    }

    /// Save PNG directly to a given directory (or Desktop if omitted) and throw detailed error on failure.
    public static func savePNGThrowing(
        _ image: CGImage,
        directory: URL? = nil,
        date: Date = Date(),
        scale: CGFloat = 1
    ) throws -> URL {
        let dir = directory ?? defaultSaveDirectory
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw ExportError.writeFailed(error)
        }
        guard let data = pngData(image) else {
            throw ExportError.encodingFailed
        }
        let baseName = timestampedFilename(date: date, scale: scale, format: .png)
        let stem = baseName.hasSuffix(".png") ? String(baseName.dropLast(4)) : baseName
        var url = dir.appendingPathComponent(baseName)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(stem)_\(n).png")
            n += 1
        }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            throw ExportError.writeFailed(error)
        }
    }

    /// Save PNG directly. Returns the file URL on success, nil on failure.
    @discardableResult
    public static func savePNG(_ image: CGImage, directory: URL? = nil) -> URL? {
        do {
            return try savePNGThrowing(image, directory: directory)
        } catch {
            NSLog("AlmaSnap savePNG failed: \(error)")
            return nil
        }
    }
}
