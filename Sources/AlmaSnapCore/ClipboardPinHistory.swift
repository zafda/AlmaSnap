import AppKit
import CoreGraphics
import Foundation

/// One pin-able clipboard snapshot: an image or a text block.
struct ClipboardPinItem: Equatable {
    enum Kind: Equatable {
        case image(pngData: Data, pixelWidth: Int, pixelHeight: Int)
        case text(String)
    }

    let kind: Kind
}

/// In-memory clipboard history used by pin-from-clipboard.
/// Successive pin triggers walk backward from the newest copy once, then stay on the newest copy.
final class ClipboardPinHistory {
    static let capacity = 3

    private(set) var items: [ClipboardPinItem] = []
    private var nextIndex = -1
    private var walkCompleted = false
    private var lastChangeCount: Int?

    /// Record the pasteboard when `changeCount` advances. Unchanged pasteboards leave the walk cursor alone.
    @discardableResult
    func observe(_ pasteboard: NSPasteboard) -> Bool {
        let changeCount = pasteboard.changeCount
        guard lastChangeCount != changeCount else { return false }
        lastChangeCount = changeCount
        guard let item = Self.item(from: pasteboard) else { return false }

        if items.last == item {
            nextIndex = items.isEmpty ? -1 : items.count - 1
            walkCompleted = false
            return true
        }

        items.append(item)
        if items.count > Self.capacity {
            let overflow = items.count - Self.capacity
            items.removeFirst(overflow)
        }
        nextIndex = items.count - 1
        walkCompleted = false
        return true
    }

    /// Next history item, newest first. After one full walk, later pins stay on the newest copy.
    func popNext() -> ClipboardPinItem? {
        guard let newest = items.last else { return nil }
        if walkCompleted {
            return newest
        }
        guard nextIndex >= 0, nextIndex < items.count else {
            walkCompleted = true
            return newest
        }
        let item = items[nextIndex]
        nextIndex -= 1
        if nextIndex < 0 {
            walkCompleted = true
        }
        return item
    }

    static func item(from pasteboard: NSPasteboard) -> ClipboardPinItem? {
        if let image = ExportService.readImageFromPasteboard(pasteboard),
           let png = ExportService.pngData(image) {
            return ClipboardPinItem(
                kind: .image(pngData: png, pixelWidth: image.width, pixelHeight: image.height)
            )
        }
        if let text = ExportService.readTextFromPasteboard(pasteboard) {
            return ClipboardPinItem(kind: .text(text))
        }
        return nil
    }
}
