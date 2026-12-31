import AppKit
import CoreGraphics

/// Borderless panel that can become key (needed to receive keyboard events).
public final class OverlayPanel: NSPanel {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }
}

/// Orchestrates: capture -> overlay panels -> selection -> toolbar -> annotations -> output.
public final class OverlayController: NSObject {
    public enum State: Equatable {
        case idle
        case capturing
        case selecting
        case locked
    }

    public static let shared = OverlayController()

    public static let overlayWindowLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)

    public private(set) var state: State = .idle
    public var isActive: Bool { state != .idle }
    public private(set) var isPresentingSavePanel = false

    private var panels: [OverlayPanel] = []
    private var views: [OverlayView] = []
    private var activeView: OverlayView?
    private var toolbar: ToolbarView?
    private var doc = AnnotationDocument()
    private var keyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var previousFrontmostApp: NSRunningApplication?
    private var primaryHeight: CGFloat = 0
    private var captureGeneration: UInt64 = 0

    internal var currentPanels: [OverlayPanel] { panels }
    internal var currentActiveView: OverlayView? { activeView }
    internal var saveDefaults: UserDefaults = .standard
    public var savePanelPresenter: ExportService.SavePanelPresenter?
    public static let defaultLineWidthCycle: [CGFloat] = [2, 4, 6] // points (小/中/大 -> 4/8/12px @2x)
    public static let defaultLineWidthIndex: Int = 1 // 默认中档 (4pt / 8px @2x)

    private var currentTool: AnnotationTool? = nil
    private var currentColor: RGBA = .red
    private let lineWidthCycle: [CGFloat] = OverlayController.defaultLineWidthCycle
    private var lineWidthIndex = OverlayController.defaultLineWidthIndex

    public var onOCR: ((CGImage) -> Void)?
    public var onError: ((String) -> Void)?
    public var onFinish: (() -> Void)?
    /// Test override for overlay-local shortcuts; production loads persisted trigger settings.
    internal var overlayShortcutSettingsOverride: TriggerSettings?

    /// Last AlmaSnap capture placement in CG global points, used to pin clipboard images at the original screenshot origin.
    public private(set) var lastCapturePlacement: CapturePlacement?

    public struct CapturePlacement: Equatable {
        public var rectCG: CGRect
        public var pixelWidth: Int
        public var pixelHeight: Int
    }

    private override init() { super.init() }

    // MARK: - Start

    public func start() {
        guard state == .idle else { return }
        capturePreviousFrontmostApp()
        state = .capturing
        captureGeneration &+= 1
        let gen = captureGeneration
        Task { @MainActor in
            do {
                let displays = try await CaptureService.captureAllDisplays()
                guard self.state == .capturing, self.captureGeneration == gen else { return }
                self.present(displays: displays)
            } catch {
                guard self.state == .capturing, self.captureGeneration == gen else { return }
                self.state = .idle
                self.previousFrontmostApp = nil
                self.onError?((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func capturePreviousFrontmostApp() {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        } else {
            previousFrontmostApp = nil
        }
    }

    @MainActor
    internal func present(displays: [DisplayInfo]) {
        guard !displays.isEmpty else {
            state = .idle
            previousFrontmostApp = nil
            onError?(CaptureError.noDisplays.errorDescription ?? "没有找到可用的显示器。")
            return
        }
        if previousFrontmostApp == nil {
            capturePreviousFrontmostApp()
        }
        primaryHeight = NSScreen.screens.first?.frame.height ?? displays[0].frameCG.height
        doc = AnnotationDocument()
        currentTool = nil
        currentColor = .red
        lineWidthIndex = Self.defaultLineWidthIndex
        state = .selecting
        let copyColorHotKey = (overlayShortcutSettingsOverride ?? TriggerSettings.load()).copyColorHotKey

        for d in displays {
            let panelFrame = appKitRect(fromCG: d.frameCG, primaryHeight: primaryHeight)
            let panel = OverlayPanel(contentRect: panelFrame,
                                     styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isFloatingPanel = true
            panel.becomesKeyOnlyIfNeeded = false
            panel.hidesOnDeactivate = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = Self.overlayWindowLevel
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.ignoresMouseEvents = false
            panel.acceptsMouseMovedEvents = true

            let view = OverlayView(display: d)
            view.currentTool = currentTool
            view.currentColor = currentColor
            view.currentLineWidth = lineWidthCycle[lineWidthIndex] * d.effectiveScaleX
            view.copyColorHotKey = copyColorHotKey
            panel.contentView = view
            wire(view: view)
            panels.append(panel)
            views.append(view)
        }

        // Show all panels; activate before making the cursor's screen key so macOS routes Esc/Enter reliably.
        let mouseScreenPoint = NSEvent.mouseLocation
        let cgMouse = CGPoint(x: mouseScreenPoint.x, y: primaryHeight - mouseScreenPoint.y)
        let initialIndex = panels.firstIndex { $0.frame.contains(mouseScreenPoint) } ?? 0
        let initialPanel = panels[initialIndex]
        let initialView = views[initialIndex]
        // Keep every screen uniformly dimmed on open until the user actually moves the pointer.
        for view in views {
            let localPt = CGPoint(
                x: cgMouse.x - view.display.frameCG.minX,
                y: cgMouse.y - view.display.frameCG.minY
            )
            view.armHoverAfterPointerMotion(from: localPt)
        }

        // Order panels on-screen first so macOS doesn't reject activation on a freshly launched
        // accessory app (window count == 0), then activate and make the cursor's panel key.
        for panel in panels {
            panel.orderFrontRegardless()
        }
        NSApp.activate(ignoringOtherApps: true)
        initialPanel.makeKeyAndOrderFront(nil)
        activeView = initialView
        initialPanel.makeFirstResponder(initialView)
        installKeyMonitor()
    }

    private func wire(view: OverlayView) {
        view.onHoverActivated = { [weak self, weak view] in
            guard let self, let view else { return }
            for other in self.views where other !== view {
                other.clearHover(disarmInitialWait: true)
            }
        }
        view.onSelectionLocked = { [weak self, weak view] rect in
            guard let self, let view else { return }
            self.state = .locked
            self.activeView = view
            self.doc = AnnotationDocument()
            for other in self.views where other !== view {
                other.clearSelection()
                other.isOtherDisplayLocked = true
            }
            view.isOtherDisplayLocked = false
            // Locking the selection activates the last shape tool so drawing starts immediately.
            self.currentTool = ToolbarView.loadLastShapeTool()
            view.currentTool = self.currentTool
            view.currentColor = self.currentColor
            view.currentLineWidth = self.lineWidthCycle[self.lineWidthIndex] * view.display.effectiveScaleX
            view.window?.makeKey()
            self.showToolbar(for: view, selection: rect)
        }
        view.onSelectionChanging = { [weak self, weak view] rect in
            guard let self, let view, view === self.activeView else { return }
            self.updateToolbarPosition(for: view, selection: rect)
        }
        view.onSelectionChanged = { [weak self, weak view] rect, annotationDeltaPx in
            guard let self, let view, view === self.activeView else { return }
            self.doc.translateAll(by: annotationDeltaPx)
            view.annotations = self.doc.items
            self.updateToolbarPosition(for: view, selection: rect)
            self.refreshToolbarState()
        }
        view.onAnnotationAdded = { [weak self, weak view] ann in
            guard let self, let view, view === self.activeView else { return }
            self.doc.add(ann)
            view.annotations = self.doc.items
            self.refreshToolbarState()
        }
        view.onAnnotationUpdated = { [weak self, weak view] idx, ann in
            guard let self, let view, view === self.activeView else { return }
            if self.doc.update(at: idx, with: ann) {
                view.annotations = self.doc.items
                self.refreshToolbarState()
            }
        }
        view.onAnnotationRemoved = { [weak self, weak view] idx in
            guard let self, let view, view === self.activeView else { return }
            if self.doc.remove(at: idx) {
                view.annotations = self.doc.items
                self.refreshToolbarState()
            }
        }
        view.onCancel = { [weak self] in self?.cancel() }
        view.onCopy = { [weak self] in self?.copyResult() }
    }

    // MARK: - Toolbar layout & wiring

    /// Compute toolbar origin inside `bounds`: below selection -> above selection -> inside bottom of selection.
    public static func toolbarOrigin(for selection: CGRect, toolbarSize: CGSize, in bounds: CGRect) -> CGPoint {
        let margin: CGFloat = 4
        let gap: CGFloat = 10
        let x = max(margin, min(selection.minX, bounds.width - toolbarSize.width - margin))

        // 1. Below selection
        let belowY = selection.maxY + gap
        if belowY + toolbarSize.height <= bounds.height - margin {
            return CGPoint(x: x, y: belowY)
        }
        // 2. Above selection
        let aboveY = selection.minY - toolbarSize.height - gap
        if aboveY >= margin {
            return CGPoint(x: x, y: aboveY)
        }
        // 3. Fallback: inside bottom of selection / screen
        let insideY = max(margin, min(selection.maxY - toolbarSize.height - gap, bounds.height - toolbarSize.height - margin))
        return CGPoint(x: x, y: insideY)
    }

    private func showToolbar(for view: OverlayView, selection: CGRect) {
        toolbar?.removeFromSuperview()
        let tb = ToolbarView(width: ToolbarView.estimatedWidth())
        tb.frame.origin = Self.toolbarOrigin(for: selection, toolbarSize: tb.frame.size, in: view.bounds)
        tb.setSelectedTool(currentTool)
        tb.setColor(currentColor)
        tb.setLineWidthIndex(lineWidthIndex)
        tb.setUndoRedo(canUndo: doc.canUndo, canRedo: doc.canRedo)

        tb.onSelectTool = { [weak self] tool in
            self?.selectTool(tool)
        }
        tb.onSelectColor = { [weak self] color in
            self?.selectColor(color)
        }
        tb.onSelectLineWidth = { [weak self] index in
            self?.selectLineWidth(index)
        }
        tb.onUndo = { [weak self] in self?.undo() }
        tb.onRedo = { [weak self] in self?.redo() }
        tb.onCopy = { [weak self] in self?.copyResult() }
        tb.onSave = { [weak self] in self?.saveResult() }
        tb.onPin = { [weak self] in self?.pinResult() }
        tb.onOCR = { [weak self] in self?.ocrResult() }
        tb.onCancel = { [weak self] in self?.cancel() }

        view.addSubview(tb)
        toolbar = tb
    }

    private func updateToolbarPosition(for view: OverlayView, selection: CGRect) {
        guard let tb = toolbar else { return }
        tb.frame.origin = Self.toolbarOrigin(for: selection, toolbarSize: tb.frame.size, in: view.bounds)
    }

    private func selectTool(_ tool: AnnotationTool?) {
        if activeView?.isTextEditing == true {
            activeView?.commitInlineTextIfNeeded()
        }
        currentTool = tool
        for v in views { v.currentTool = tool }
        toolbar?.setSelectedTool(tool)
    }

    private func toggleTool(_ tool: AnnotationTool) {
        selectTool(currentTool == tool ? nil : tool)
    }

    private func selectColor(_ color: RGBA) {
        currentColor = color
        for v in views { v.currentColor = color }
        toolbar?.setColor(color)
    }

    private func selectLineWidth(_ index: Int) {
        let clamped = max(0, min(index, lineWidthCycle.count - 1))
        guard clamped != lineWidthIndex else {
            toolbar?.setLineWidthIndex(lineWidthIndex)
            return
        }
        lineWidthIndex = clamped
        for v in views {
            v.currentLineWidth = lineWidthCycle[lineWidthIndex] * v.display.effectiveScaleX
        }
        toolbar?.setLineWidthIndex(lineWidthIndex)
    }

    private func hideTextInputIfNeeded() {
        for v in views { v.cancelTextInput() }
    }

    private func refreshToolbarState() {
        toolbar?.setUndoRedo(canUndo: doc.canUndo, canRedo: doc.canRedo)
    }

    // MARK: - Keyboard

    private func installKeyMonitor() {
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard let self, self.isActive, !self.isPresentingSavePanel else { return event }
                return self.handleKey(event) ? nil : event
            }
        }
        if globalKeyMonitor == nil {
            // Fallback global Esc listener: even if macOS denies/steals frontmost focus from the
            // borderless overlay panel, pressing Esc still exits the overlay cleanly.
            globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                let keyCode = event.keyCode
                DispatchQueue.main.async {
                    _ = self?.handleGlobalEscapeIfNeeded(keyCode: keyCode)
                }
            }
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
        if let gm = globalKeyMonitor {
            NSEvent.removeMonitor(gm)
            globalKeyMonitor = nil
        }
    }

    @discardableResult
    internal func handleGlobalEscapeIfNeeded(keyCode: UInt16) -> Bool {
        guard isActive, !isPresentingSavePanel, keyCode == 53 else { return false }
        if let v = activeView, v.isTextEditing { return false }
        cancel()
        return true
    }

    internal func handleKey(_ event: NSEvent) -> Bool {
        if isPresentingSavePanel {
            return false
        }
        // When inline text editing is active, pass ALL keys (including Esc for IME candidate dismissal)
        // directly to NSTextField; cancelOperation(_:) handles Esc when IME is not active.
        if let v = activeView, v.isTextEditing {
            return false
        }

        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch event.keyCode {
        case 53: // Esc
            cancel(); return true
        case 51, 117: // Delete / Forward Delete
            if state == .locked, activeView?.deleteSelectedAnnotationIfNeeded() == true {
                return true
            }
        case 36, 76: // Return / Enter
            if state == .locked { copyResult() }
            return true
        default:
            break
        }

        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        if flags == .command {
            switch chars {
            case "c": copyResult(); return true
            case "s": saveResult(); return true
            case "z": undo(); return true
            case "d": pinResult(); return true
            default: break
            }
        } else if flags == [.command, .shift] {
            switch chars {
            case "z": redo(); return true
            case "s": saveResult(); return true
            default: break
            }
        }

        let overlaySettings = overlayShortcutSettingsOverride ?? TriggerSettings.load()
        if let combo = overlaySettings.copyColorHotKey, combo.matches(event) {
            _ = copyCurrentPointerColor()
            return true
        }

        if flags.isEmpty && state == .locked {
            switch chars {
            case "r": toggleTool(.rect); return true
            case "o": toggleTool(.ellipse); return true
            case "a": toggleTool(.arrow); return true
            case "p": toggleTool(.pen); return true
            case "m": toggleTool(.mosaic); return true
            case "t": toggleTool(.text); return true
            case "n": toggleTool(.step); return true
            case "d": pinResult(); return true
            case "i": ocrResult(); return true
            default: break
            }
        }
        return false
    }

    /// Copy the frozen screenshot pixel under the pointer as `#RRGGBB` and keep the overlay open.
    @discardableResult
    internal func copyCurrentPointerColor() -> String? {
        let view = views.first(where: { $0.currentPointerHexColor() != nil }) ?? activeView
        guard let view, let hex = view.currentPointerHexColor() else { return nil }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(hex, forType: .string)
        view.showCopiedColorHint(hex)
        return hex
    }

    // MARK: - Actions

    /// Commit any active inline text and return the final selection image with annotations
    /// (reusing OverlayView's cached committed bitmap when already up to date).
    public func renderedFinalImage() -> CGImage? {
        activeView?.commitInlineTextIfNeeded()
        guard let v = activeView else { return nil }
        return v.renderedCommittedImage()
    }

    public func undo() {
        if activeView?.isTextEditing == true {
            activeView?.cancelTextInput()
        }
        guard doc.undo() else { return }
        applyDoc()
    }

    public func redo() {
        if activeView?.isTextEditing == true {
            activeView?.cancelTextInput()
        }
        guard doc.redo() else { return }
        applyDoc()
    }

    private func applyDoc() {
        activeView?.annotations = doc.items
        refreshToolbarState()
    }

    public func copyResult() {
        guard let img = renderedFinalImage() else { return }
        rememberCurrentCapture(image: img)
        // Dismiss overlay panels BEFORE pasteboard encoding so the UI closes instantaneously.
        finish()
        ExportService.copyToPasteboard(img)
    }

    internal func rememberCurrentCapture(image: CGImage) {
        guard let v = activeView else { return }
        lastCapturePlacement = CapturePlacement(
            rectCG: v.lockedSelection.shifted(by: v.display.frameCG.origin),
            pixelWidth: image.width,
            pixelHeight: image.height
        )
    }

    public func rememberCapturePlacement(rectCG: CGRect, pixelWidth: Int, pixelHeight: Int) {
        lastCapturePlacement = CapturePlacement(rectCG: rectCG, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
    }

    private func lowerPanelsForModal() {
        for p in panels {
            p.level = .normal
            p.ignoresMouseEvents = true
        }
    }

    private func restorePanelsAfterModal(focusing active: OverlayView) {
        guard isActive else { return }
        for p in panels {
            p.isFloatingPanel = true
            p.level = Self.overlayWindowLevel
            p.ignoresMouseEvents = false
        }
        NSApp.activate(ignoringOtherApps: true)
        for p in panels {
            if p === active.window {
                p.makeKeyAndOrderFront(nil)
            } else {
                p.orderFrontRegardless()
            }
        }
        active.window?.makeFirstResponder(active)
    }

    @discardableResult
    public func saveResult() -> URL? {
        guard !isPresentingSavePanel, let active = activeView else { return nil }
        active.commitInlineTextIfNeeded()
        guard active.croppedBase != nil else { return nil }

        let scale = active.display.effectiveScaleX
        let errHandler = onError

        // Lower overlay panels and pause local key interception while the native Save panel is modal
        // so the dialog (and any system sheets / TCC prompts) appears cleanly above the frozen capture.
        // Render only AFTER the user confirms a destination to avoid extra memory & wasted work on cancel.
        isPresentingSavePanel = true
        lowerPanelsForModal()

        guard let destination = ExportService.chooseSaveDestination(
            scale: scale,
            defaults: saveDefaults,
            presenter: savePanelPresenter
        ) else {
            restorePanelsAfterModal(focusing: active)
            isPresentingSavePanel = false
            return nil
        }

        guard let img = renderedFinalImage() else {
            restorePanelsAfterModal(focusing: active)
            isPresentingSavePanel = false
            return nil
        }

        do {
            let savedURL = try ExportService.writeImageThrowing(img, to: destination.url, format: destination.format)
            ExportService.rememberSaveDirectory(savedURL.deletingLastPathComponent(), defaults: saveDefaults)
            rememberCurrentCapture(image: img)
            isPresentingSavePanel = false
            finish()
            return savedURL
        } catch {
            // Keep overlay lowered & key monitor paused while displaying the error alert.
            errHandler?((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            restorePanelsAfterModal(focusing: active)
            isPresentingSavePanel = false
            return nil
        }
    }

    public func pinResult() {
        guard let img = renderedFinalImage(), let v = activeView else { return }
        let rectCG = v.lockedSelection.shifted(by: v.display.frameCG.origin)
        rememberCurrentCapture(image: img)
        let savedPrimaryHeight = primaryHeight
        finish(restorePreviousApp: false)
        let controller = PinWindowController(image: img, atScreenRect: rectCG, primaryHeight: savedPrimaryHeight)
        controller.show()
        PinWindowController.retain(controller)
    }

    public func ocrResult() {
        guard let img = renderedFinalImage() else { return }
        let cb = onOCR
        finish(restorePreviousApp: false)
        let cancelToken = OCRCancellationToken()
        let resultWindow = OCRResultWindowController.showLoading(text: "识别中…", image: img)
        resultWindow.onClose = {
            cancelToken.cancel()
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak resultWindow] in
            do {
                let lines = try OCRService.recognizeIsolated(image: img, cancellationToken: cancelToken)
                DispatchQueue.main.async {
                    guard let resultWindow, !resultWindow.isClosed else { return }
                    cb?(img)
                    resultWindow.update(lines: lines)
                }
            } catch OCRError.cancelled {
                // Window was closed while OCR was running; discard silently.
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                DispatchQueue.main.async {
                    guard let resultWindow, !resultWindow.isClosed else { return }
                    resultWindow.showError(msg)
                }
            }
        }
    }

    public func cancel() {
        finish(restorePreviousApp: true)
    }

    public func finish() {
        finish(restorePreviousApp: true)
    }

    internal static func shouldRestorePreviousAppFocus(windows: [NSWindow]) -> Bool {
        // Ignore hidden windows, non-key system windows (such as NSStatusBarWindow for the menu-bar icon),
        // and floating PinPanels so focus reliably returns to the previously active app.
        windows.allSatisfy { !$0.isVisible || !$0.canBecomeKey || $0 is PinPanel }
    }

    internal func finish(restorePreviousApp: Bool) {
        captureGeneration &+= 1
        isPresentingSavePanel = false
        hideTextInputIfNeeded()
        removeKeyMonitor()
        toolbar?.removeFromSuperview()
        toolbar = nil
        for p in panels {
            p.ignoresMouseEvents = true
            p.alphaValue = 0
            p.orderOut(nil)
            p.contentView = nil
            p.close()
        }
        panels.removeAll()
        views.removeAll()
        activeView = nil
        doc = AnnotationDocument()
        overlayShortcutSettingsOverride = nil
        state = .idle
        NSCursor.arrow.set()
        let prevApp = previousFrontmostApp
        previousFrontmostApp = nil
        onFinish?()
        if restorePreviousApp,
           let prevApp,
           !prevApp.isTerminated,
           NSApp.isActive,
           Self.shouldRestorePreviousAppFocus(windows: NSApp.windows) {
            prevApp.activate(options: [])
        }
    }
}

extension CGRect {
    func shifted(by p: CGPoint) -> CGRect { offsetBy(dx: p.x, dy: p.y) }
}
