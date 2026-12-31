import AppKit
import CoreGraphics

/// A borderless always-on-top window showing a pinned screenshot. Draggable, edge/corner & scroll-wheel resizable, hover close button, double-click / Esc to close.
public final class PinWindowController: NSObject, NSWindowDelegate {
    /// Transparent margin around the pinned image reserved for its self-rendered drop shadow
    /// so the shadow stays crisp when unfocused and is preserved in ScreenCaptureKit captures.
    public static let shadowInsets = NSEdgeInsets(top: 14, left: 18, bottom: 24, right: 18)

    private static var registry: [PinWindowController] = []

    public static func retain(_ c: PinWindowController) {
        registry.removeAll { $0.isClosed }
        if !registry.contains(where: { $0 === c }) {
            registry.append(c)
        }
    }

    /// Window IDs (`CGWindowID`) of all currently visible pinned screenshot windows,
    /// so screen capture preserves pinned screenshots instead of excluding them.
    @MainActor
    public static func activeWindowIDs() -> Set<CGWindowID> {
        registry.removeAll { $0.isClosed }
        return Set(registry.compactMap(\.windowID))
    }

    /// Map of active pinned window IDs to their visible image bounds in CG global coordinates
    /// (excluding the transparent drop-shadow margin).
    @MainActor
    public static func activeImageRectsCG(primaryHeight: CGFloat) -> [CGWindowID: CGRect] {
        registry.removeAll { $0.isClosed }
        let insets = Self.shadowInsets
        var rects: [CGWindowID: CGRect] = [:]
        for controller in registry {
            guard let id = controller.windowID, let frame = controller.windowFrame else { continue }
            let appKitImageRect = NSRect(
                x: frame.minX + insets.left,
                y: frame.minY + insets.bottom,
                width: max(1, frame.width - insets.left - insets.right),
                height: max(1, frame.height - insets.top - insets.bottom)
            )
            rects[id] = cgRect(fromAppKit: appKitImageRect, primaryHeight: primaryHeight)
        }
        return rects
    }

    /// Hide transient hover controls (such as the close button) before taking a new screenshot
    /// so captures preserve the pinned image and its shadow cleanly without stray UI chrome.
    @MainActor
    public static func hideAllHoverUI() {
        registry.removeAll { $0.isClosed }
        for controller in registry {
            controller.imageView?.setHovering(false, animated: false)
            controller.window?.displayIfNeeded()
        }
    }

    private let image: CGImage
    private let pinnedText: String?
    private let screenRectCG: CGRect
    private let primaryHeight: CGFloat
    private var window: PinPanel?
    public private(set) var imageView: PinImageView?
    public private(set) var isClosed = false

    public var windowID: CGWindowID? {
        guard !isClosed, let num = window?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    public var isVisible: Bool {
        !isClosed && (window?.isVisible == true)
    }

    internal var pinnedTextForTesting: String? { pinnedText }
    internal var pinnedPixelSizeForTesting: CGSize {
        CGSize(width: image.width, height: image.height)
    }

    public var windowFrame: NSRect? {
        window?.frame
    }

    public init(image: CGImage, atScreenRect rectCG: CGRect, primaryHeight: CGFloat, pinnedText: String? = nil) {
        self.image = image
        self.pinnedText = pinnedText
        self.screenRectCG = rectCG
        self.primaryHeight = primaryHeight
        super.init()
    }

    public func show() {
        guard !isClosed else { return }
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            if let iv = imageView { existing.makeFirstResponder(iv) }
            Self.retain(self)
            return
        }
        let w = max(20, screenRectCG.width), h = max(20, screenRectCG.height)
        let appKit = appKitRect(fromCG: screenRectCG, primaryHeight: primaryHeight)
        let insets = Self.shadowInsets
        let panelRect = NSRect(
            x: appKit.minX - insets.left,
            y: appKit.minY - insets.bottom,
            width: w + insets.left + insets.right,
            height: h + insets.top + insets.bottom
        )
        let panel = PinPanel(contentRect: panelRect,
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Render our own drop shadow inside the padded content buffer instead of relying on
        // WindowServer's external shadow (which fades when inactive and can drop during SCK re-capture).
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false
        panel.acceptsMouseMovedEvents = true
        panel.delegate = self

        let iv = PinImageView(frame: NSRect(origin: .zero, size: panelRect.size), contentInsets: insets)
        iv.image = image
        iv.controller = self
        panel.contentView = iv
        imageView = iv
        window = panel

        Self.retain(self)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(iv)
    }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        window?.delegate = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
        imageView?.image = nil
        imageView?.controller = nil
        imageView = nil
        Self.registry.removeAll { $0 === self || $0.isClosed }
    }

    public func windowWillClose(_ notification: Notification) {
        close()
    }

    public func copyImage() {
        if let pinnedText {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(pinnedText, forType: .string)
            return
        }
        ExportService.copyToPasteboard(image)
    }

    @discardableResult
    public func saveImage(
        defaults: UserDefaults = .standard,
        presenter: ExportService.SavePanelPresenter? = nil
    ) -> URL? {
        guard !ExportService.isPresentingSavePanel else { return nil }
        let scale = screenRectCG.width > 0 ? CGFloat(image.width) / screenRectCG.width : 1
        do {
            return try ExportService.saveImageWithPanel(
                image,
                scale: scale,
                defaults: defaults,
                presenter: presenter
            )
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = "保存失败"
            a.informativeText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            a.alertStyle = .warning
            a.addButton(withTitle: "好")
            a.runModal()
            return nil
        }
    }
}

public final class PinPanel: NSPanel {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }
}

public final class PinImageView: NSView {
    public var image: CGImage? { didSet { needsDisplay = true } }
    public weak var controller: PinWindowController?
    public let contentInsets: NSEdgeInsets

    private static let resizeOuterMargin: CGFloat = 6
    private static let minimumResizeSide: CGFloat = 40
    private static let maximumZoomSide: CGFloat = 8000
    private static let discreteScrollSensitivity: CGFloat = 0.06
    private static let preciseScrollSensitivity: CGFloat = 0.0045
    private static let maxDiscreteScrollDelta: CGFloat = 5
    private static let maxPreciseScrollDelta: CGFloat = 60

    /// Convert a vertical scroll delta into a proportional zoom multiplier.
    /// Physical wheel "roll up/away" and trackpad two-finger "push up" both zoom in (> 1),
    /// regardless of macOS Natural Scrolling direction.
    public static func scrollScaleFactor(
        deltaY: CGFloat,
        hasPreciseScrollingDeltas: Bool,
        isDirectionInverted: Bool
    ) -> CGFloat? {
        guard deltaY.isFinite, deltaY != 0 else { return nil }
        let effectiveDelta = isDirectionInverted ? -deltaY : deltaY
        let exponent: CGFloat
        if hasPreciseScrollingDeltas {
            let clamped = min(max(effectiveDelta, -maxPreciseScrollDelta), maxPreciseScrollDelta)
            exponent = clamped * preciseScrollSensitivity
        } else {
            let clamped = min(max(effectiveDelta, -maxDiscreteScrollDelta), maxDiscreteScrollDelta)
            exponent = clamped * discreteScrollSensitivity
        }
        guard exponent != 0 else { return nil }
        return exp(exponent)
    }

    private struct ResizeDragState {
        let handle: SelectionHitTarget
        let startScreenPoint: NSPoint
        let initialImageFrameScreen: NSRect
    }

    private let closeButton: PinCloseButton
    private var hoverTrackingArea: NSTrackingArea?
    private var activeResize: ResizeDragState?
    public private(set) var isHovering: Bool = false

    public var isCloseButtonVisible: Bool {
        !closeButton.isHidden && closeButton.alphaValue > 0.01
    }

    public var closeButtonFrame: NSRect {
        closeButton.frame
    }

    public var imageRect: CGRect {
        CGRect(
            x: contentInsets.left,
            y: contentInsets.bottom,
            width: max(1, bounds.width - contentInsets.left - contentInsets.right),
            height: max(1, bounds.height - contentInsets.top - contentInsets.bottom)
        )
    }

    private var hasShadowPadding: Bool {
        contentInsets.top > 0 || contentInsets.left > 0 || contentInsets.bottom > 0 || contentInsets.right > 0
    }

    public init(frame frameRect: NSRect, contentInsets: NSEdgeInsets = NSEdgeInsetsZero) {
        self.contentInsets = contentInsets
        self.closeButton = PinCloseButton(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        super.init(frame: frameRect)
        closeButton.target = self
        closeButton.action = #selector(closeAction)
        closeButton.isHidden = true
        closeButton.alphaValue = 0
        addSubview(closeButton)
        updateCloseButtonFrame()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func layout() {
        super.layout()
        updateCloseButtonFrame()
    }

    private func updateCloseButtonFrame() {
        let r = imageRect
        let size = min(22, max(16, min(r.width, r.height) - 4))
        let inset: CGFloat = min(6, max(2, (min(r.width, r.height) - size) / 2))
        let x = max(r.minX + 2, r.maxX - size - inset)
        let y = max(r.minY + 2, r.maxY - size - inset)
        closeButton.frame = NSRect(x: x.rounded(), y: y.rounded(), width: size, height: size)
        closeButton.updateAppearance()
    }

    private var interactiveRect: CGRect {
        imageRect
            .insetBy(dx: -Self.resizeOuterMargin, dy: -Self.resizeOuterMargin)
            .union(closeButton.frame)
            .intersection(bounds)
    }

    /// Hit-test a local view point (AppKit bottom-left coordinates) against the 8 resize handles and interior.
    public func resizeHitTarget(at point: NSPoint) -> SelectionHitTarget? {
        if !closeButton.isHidden && closeButton.frame.contains(point) {
            return nil
        }
        return appKitHitTarget(
            at: point,
            for: imageRect,
            handleRadius: Self.resizeOuterMargin,
            outerEdgeTolerance: Self.resizeOuterMargin,
            innerEdgeTolerance: 5
        )
    }

    /// Return the cursor expected at `point` in `PinImageView` local coordinates.
    public func cursor(at point: NSPoint) -> NSCursor {
        if !closeButton.isHidden && closeButton.frame.contains(point) {
            return .pointingHand
        }
        guard let target = resizeHitTarget(at: point) else {
            return .arrow
        }
        return ResizeCursors.cursor(for: target, inside: .arrow)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let ta = NSTrackingArea(
            rect: interactiveRect,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        hoverTrackingArea = ta
    }

    public override func resetCursorRects() {
        refreshCursorAtCurrentMouseLocation()
    }

    public override func cursorUpdate(with event: NSEvent) {
        if let activeResize {
            ResizeCursors.cursor(for: activeResize.handle, inside: .arrow).set()
            return
        }
        let p = convert(event.locationInWindow, from: nil)
        updateCursor(at: p)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if !closeButton.isHidden && closeButton.frame.contains(local) {
            return closeButton
        }
        return resizeHitTarget(at: local) != nil ? self : nil
    }

    public func setHovering(_ hovering: Bool, animated: Bool = true) {
        guard hovering != isHovering else { return }
        isHovering = hovering
        if hovering {
            closeButton.isHidden = false
            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.12
                    closeButton.animator().alphaValue = 1
                }
            } else {
                closeButton.alphaValue = 1
            }
        } else {
            if animated {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.12
                    closeButton.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    guard let self, !self.isHovering else { return }
                    self.closeButton.isHidden = true
                })
            } else {
                closeButton.alphaValue = 0
                closeButton.isHidden = true
            }
        }
    }

    public func triggerCloseButton() {
        closeAction()
    }

    public override func mouseEntered(with event: NSEvent) {
        setHovering(true)
        let p = convert(event.locationInWindow, from: nil)
        updateCursor(at: p)
    }

    public override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        setHovering(interactiveRect.contains(p))
        updateCursor(at: p)
    }

    public override func mouseExited(with event: NSEvent) {
        setHovering(false)
        if activeResize == nil {
            NSCursor.arrow.set()
        }
    }

    private func updateCursor(at point: NSPoint) {
        cursor(at: point).set()
    }

    private func refreshCursorAtCurrentMouseLocation() {
        if let activeResize {
            ResizeCursors.cursor(for: activeResize.handle, inside: .arrow).set()
            return
        }
        guard let window else { return }
        let loc = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if interactiveRect.contains(loc) {
            updateCursor(at: loc)
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let image else { return }
        let targetRect = imageRect

        if hasShadowPadding {
            // Paint dual-layer shadow strictly outside targetRect so the pinned image always keeps
            // a crisp floating shadow (even when unfocused or captured by ScreenCaptureKit).
            ctx.saveGState()
            let outsideClip = CGMutablePath()
            outsideClip.addRect(bounds)
            outsideClip.addRect(targetRect)
            ctx.addPath(outsideClip)
            ctx.clip(using: .evenOdd)

            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -6),
                blur: 14,
                color: NSColor(calibratedWhite: 0, alpha: 0.38).cgColor
            )
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fill(targetRect)
            ctx.restoreGState()

            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -1.5),
                blur: 3.5,
                color: NSColor(calibratedWhite: 0, alpha: 0.24).cgColor
            )
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fill(targetRect)
            ctx.restoreGState()

            ctx.restoreGState()
        }

        // PinImageView uses default non-flipped (bottom-left) coordinates: CGContext.draw renders CGImage upright.
        ctx.saveGState()
        ctx.interpolationQuality = .high
        ctx.draw(image, in: targetRect)
        ctx.restoreGState()

        if hasShadowPadding {
            // Subtle hairline border so light-on-light and dark-on-dark pins stay clearly separated.
            ctx.saveGState()
            ctx.setLineWidth(0.5)
            ctx.setStrokeColor(NSColor(calibratedWhite: 0, alpha: 0.22).cgColor)
            ctx.stroke(targetRect.insetBy(dx: -0.25, dy: -0.25))
            ctx.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.25).cgColor)
            ctx.stroke(targetRect.insetBy(dx: 0.25, dy: 0.25))
            ctx.restoreGState()
        }
    }

    private func screenPoint(for event: NSEvent) -> NSPoint {
        if let win = event.window ?? window, event.windowNumber != 0 {
            return win.convertPoint(toScreen: event.locationInWindow)
        }
        return event.locationInWindow
    }

    private var imageFrameInScreen: NSRect? {
        guard let frame = window?.frame else { return nil }
        return NSRect(
            x: frame.minX + contentInsets.left,
            y: frame.minY + contentInsets.bottom,
            width: max(1, frame.width - contentInsets.left - contentInsets.right),
            height: max(1, frame.height - contentInsets.top - contentInsets.bottom)
        )
    }

    public override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let target = resizeHitTarget(at: p) else { return }
        window?.makeKey()
        if target.isResizeHandle, let initialImageFrame = imageFrameInScreen {
            activeResize = ResizeDragState(
                handle: target,
                startScreenPoint: screenPoint(for: event),
                initialImageFrameScreen: initialImageFrame
            )
            ResizeCursors.cursor(for: target, inside: .arrow).set()
            return
        }
        if event.clickCount == 2 {
            controller?.close()
            return
        }
        window?.performDrag(with: event)
        if let window {
            let loc = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            setHovering(interactiveRect.contains(loc), animated: false)
            updateCursor(at: loc)
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let drag = activeResize, let window else {
            super.mouseDragged(with: event)
            return
        }
        let current = screenPoint(for: event)
        let delta = CGSize(
            width: current.x - drag.startScreenPoint.x,
            height: current.y - drag.startScreenPoint.y
        )
        let resizedImage = resizedAppKitRect(
            from: drag.initialImageFrameScreen,
            handle: drag.handle,
            delta: delta,
            minSide: Self.minimumResizeSide
        )
        let newWindowFrame = NSRect(
            x: resizedImage.minX - contentInsets.left,
            y: resizedImage.minY - contentInsets.bottom,
            width: resizedImage.width + contentInsets.left + contentInsets.right,
            height: resizedImage.height + contentInsets.top + contentInsets.bottom
        )
        window.setFrame(newWindowFrame, display: true)
        ResizeCursors.cursor(for: drag.handle, inside: .arrow).set()
    }

    public override func mouseUp(with event: NSEvent) {
        if activeResize != nil {
            activeResize = nil
            if let window {
                let loc = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                setHovering(interactiveRect.contains(loc), animated: false)
                updateCursor(at: loc)
            }
            return
        }
        super.mouseUp(with: event)
    }

    public override func scrollWheel(with event: NSEvent) {
        guard activeResize == nil else { return }
        // Ignore post-release trackpad momentum so zoom stops cleanly when fingers lift.
        guard event.momentumPhase.isEmpty else { return }
        let local = convert(event.locationInWindow, from: nil)
        guard interactiveRect.contains(local) else { return }
        guard let factor = Self.scrollScaleFactor(
            deltaY: event.scrollingDeltaY,
            hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas,
            isDirectionInverted: event.isDirectionInvertedFromDevice
        ) else {
            return
        }
        applyZoom(scaleFactor: factor, anchorInView: local)
    }

    public override func magnify(with event: NSEvent) {
        guard activeResize == nil else { return }
        let local = convert(event.locationInWindow, from: nil)
        guard interactiveRect.contains(local) else { return }
        let factor = max(0.5, min(2.0, 1.0 + event.magnification))
        guard abs(factor - 1.0) > 0.0001 else { return }
        applyZoom(scaleFactor: factor, anchorInView: local)
    }

    /// Proportionally zoom the pinned image around `anchorInView` (or image center when nil)
    /// without altering the underlying full-resolution `CGImage`.
    @discardableResult
    public func applyZoom(scaleFactor: CGFloat, anchorInView: NSPoint? = nil) -> Bool {
        guard let window, let currentImageFrame = imageFrameInScreen else { return false }

        let anchorScreen: CGPoint?
        if let anchorInView, imageRect.contains(anchorInView) {
            let winPt = convert(anchorInView, to: nil)
            anchorScreen = window.convertPoint(toScreen: winPt)
        } else {
            anchorScreen = nil
        }

        let zoomedImage = scaledAppKitRect(
            from: currentImageFrame,
            scaleFactor: scaleFactor,
            anchor: anchorScreen,
            minSide: Self.minimumResizeSide,
            maxSide: Self.maximumZoomSide
        )
        guard zoomedImage != currentImageFrame else { return false }

        let newWindowFrame = NSRect(
            x: zoomedImage.minX - contentInsets.left,
            y: zoomedImage.minY - contentInsets.bottom,
            width: zoomedImage.width + contentInsets.left + contentInsets.right,
            height: zoomedImage.height + contentInsets.top + contentInsets.bottom
        )
        window.setFrame(newWindowFrame, display: true)
        let loc = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        setHovering(interactiveRect.contains(loc), animated: false)
        updateCursor(at: loc)
        return true
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            if OverlayController.shared.isActive { return }
            controller?.close()
            return
        }
        super.keyDown(with: event)
    }

    public override func rightMouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard imageRect.contains(p) else { return }
        let menu = NSMenu()
        let copyItem = NSMenuItem(title: "复制", action: #selector(copyAction), keyEquivalent: "")
        copyItem.target = self
        menu.addItem(copyItem)
        let saveItem = NSMenuItem(title: "保存", action: #selector(saveAction), keyEquivalent: "")
        saveItem.target = self
        menu.addItem(saveItem)
        menu.addItem(.separator())
        let closeItem = NSMenuItem(title: "关闭", action: #selector(closeAction), keyEquivalent: "")
        closeItem.target = self
        menu.addItem(closeItem)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func copyAction() { controller?.copyImage() }
    @objc private func saveAction() { _ = controller?.saveImage() }
    @objc private func closeAction() { controller?.close() }
}

private final class PinCloseButton: NSButton {
    private var isButtonHovered = false
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        imagePosition = .imageOnly
        if let img = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭贴图") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold)
            image = img.withSymbolConfiguration(cfg)
        }
        contentTintColor = .white
        toolTip = "关闭贴图 (Esc / 双击)"
        wantsLayer = true
        layer?.borderWidth = 0.75
        layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.30).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 2.5
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseEntered(with event: NSEvent) {
        isButtonHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isButtonHovered = false
        updateAppearance()
    }

    func updateAppearance() {
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
        layer?.backgroundColor = isButtonHovered
            ? NSColor(calibratedRed: 0.88, green: 0.24, blue: 0.22, alpha: 0.94).cgColor
            : NSColor(calibratedWhite: 0.12, alpha: 0.78).cgColor
    }
}
