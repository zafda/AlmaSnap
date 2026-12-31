import AppKit
import CoreGraphics

/// One overlay view = one display. Covers the display's frame in view points (flipped, top-left origin).
/// Draws the frozen display snapshot, dimmed mask, selection border, magnifier, and annotation preview.
public final class OverlayView: NSView {
    /// Width of the visible selection border drawn just outside the selection rect.
    public static let selectionBorderWidth: CGFloat = 3.0
    /// Visual size of the corner and edge-midpoint resize handles.
    public static let handleSize: CGFloat = 9.0
    /// Minimum selection width/height in view points.
    public static let minSelectionSize: CGFloat = 8.0
    /// Drag distance threshold (in view points) before an initial click turns into a freeform drag selection.
    public static let dragThreshold: CGFloat = 4.0
    /// Minimum pointer travel (in view points) from the initial cursor position before hover-window detection activates.
    public static let initialHoverActivationDistance: CGFloat = 6.0

    public let display: DisplayInfo

    public var selectionRect: CGRect = .zero { didSet { needsDisplay = true } }
    public var lockedSelection: CGRect = .zero
    /// Currently highlighted window rect (in view coordinates) while hovering before locking/dragging.
    public private(set) var hoveredWindowRect: CGRect?
    public var isLocked: Bool = false {
        didSet {
            window?.invalidateCursorRects(for: self)
            refreshCursorAtCurrentMouseLocation()
            updateStepGhost()
            needsDisplay = true
        }
    }
    /// True when another display in a multi-monitor session already owns the locked selection.
    public var isOtherDisplayLocked: Bool = false

    public enum ArrowHandle: Equatable {
        case start
        case end
    }

    public enum AnnotationHandle: Equatable {
        case arrow(ArrowHandle)
        case shape(SelectionHitTarget)
    }

    private enum AnnotationDragMode: Equatable {
        case none
        case creatingArrow(startPixel: CGPoint)
        case draggingArrowHandle(index: Int, handle: ArrowHandle, originalFrom: CGPoint, originalTo: CGPoint, color: RGBA, lineWidth: CGFloat)
        case resizingShape(index: Int, handle: SelectionHitTarget, originalRect: CGRect, grabPixel: CGPoint, original: Annotation)
        case movingBody(index: Int, grabPixel: CGPoint, original: Annotation, wasAlreadySelected: Bool, didMove: Bool)
    }

    private static let arrowHandleHitRadius: CGFloat = 12
    private static let shapeHandleHitRadius: CGFloat = 10
    private static let minShapeSizePoints: CGFloat = 8

    /// Active annotation tool. `nil` means selection adjustment mode (drag interior to move, drag borders/handles to resize).
    public var currentTool: AnnotationTool? = nil {
        didSet {
            if currentTool != oldValue {
                clearAnnotationSelectionState()
                needsDisplay = true
            }
            window?.invalidateCursorRects(for: self)
            refreshCursorAtCurrentMouseLocation()
            updateStepGhost()
        }
    }
    public var currentColor: RGBA = .red {
        didSet {
            if let tf = textField {
                editingTextColor = currentColor
                tf.textColor = currentColor.nsColor
                applyTextFieldChrome(tf, color: currentColor)
            }
            if currentTool == .step {
                updateStepGhost()
            }
            if let idx = selectedAnnotationIndex,
               annotations.indices.contains(idx),
               case .mosaic = annotations[idx] {
                needsDisplay = true
            }
        }
    }
    public var currentLineWidth: CGFloat = 8 { // image pixels
        didSet {
            if currentTool == .step {
                updateStepGhost()
            }
        }
    }

    public var nextStepNumber: Int {
        annotations.reduce(into: 0) { count, item in
            if case .step = item { count += 1 }
        } + 1
    }

    private var currentStepDiameterPx: CGFloat {
        AnnotationRenderer.stepDiameter(forLineWidthPixels: currentLineWidth, scale: selectionScaleX)
    }

    public var annotations: [Annotation] = [] {
        didSet {
            validateSelectedAnnotationIndex()
            committedDirty = true
            invalidateEditCaches()
            needsDisplay = true
            updateStepGhost()
        }
    }

    public private(set) var selectedAnnotationIndex: Int?

    public var selectedArrowIndex: Int? {
        guard let idx = selectedAnnotationIndex,
              annotations.indices.contains(idx),
              case .arrow = annotations[idx] else { return nil }
        return idx
    }

    // Layered rendering caches:
    // - `backdropView`: GPU-backed static display snapshot (never redrawn on mouse move/drag)
    // - `canvasView`: transparent dynamic overlay (dimmed mask, borders, handles, live vectors)
    // - `stepGhostView`: tiny floating layer repositioned on mouse move without redrawing canvas
    // - `committedImage`: cached bitmap of committed annotations (rebuilt only on doc change, reused on export)
    private let backdropView: OverlayBackdropView
    private let canvasView: OverlayCanvasView
    private let stepGhostView: StepGhostView

    public private(set) var croppedBase: CGImage?
    private var committedImage: CGImage?
    private var committedDirty = true
    private var editBaseImage: CGImage?
    private var editBaseIndex: Int?
    private var editHasMosaicAbove = false
    private var textEditBaseImage: CGImage?
    private var textEditBaseIndex: Int?
    private var lastHoveredEditableAnnotation = false

    public var onSelectionLocked: ((CGRect) -> Void)?
    /// Fired continuously while resizing or moving a locked selection (used to keep toolbar positioned).
    public var onSelectionChanging: ((CGRect) -> Void)?
    /// Fired after a resize or move finishes and `croppedBase` has been re-cropped.
    /// Second parameter is the pixel delta to apply to existing annotations so they stay anchored to screen content.
    public var onSelectionChanged: ((CGRect, CGPoint) -> Void)?
    public var onAnnotationAdded: ((Annotation) -> Void)?
    public var onAnnotationUpdated: ((Int, Annotation) -> Void)?
    public var onAnnotationRemoved: ((Int) -> Void)?
    /// Fired when this display begins/updates hover-window preview so other displays clear stale hover highlights.
    public var onHoverActivated: (() -> Void)?
    public var onCancel: (() -> Void)?
    public var onCopy: (() -> Void)?

    private enum LockedDragMode {
        case none
        case moving(initialRect: CGRect, startPoint: CGPoint, didMove: Bool)
        case resizing(handle: SelectionHitTarget, initialRect: CGRect, startPoint: CGPoint, didResize: Bool)
        case annotating(startPoint: CGPoint)
    }

    // Drag & live annotation state
    private var dragStart: CGPoint?
    private var dragging = false
    private var isFreeformDragging = false
    private var pendingWindowRect: CGRect?
    private var awaitingInitialHoverMotionFrom: CGPoint?
    private var lockedDragMode: LockedDragMode = .none {
        didSet {
            if currentTool == .step {
                updateStepGhost()
            }
        }
    }
    private var livePenPoints: [CGPoint] = []
    private var liveAnnotation: Annotation?
    private var annotationDragMode: AnnotationDragMode = .none {
        didSet {
            if currentTool == .step {
                updateStepGhost()
            }
        }
    }
    private var editingAnnotationIndex: Int?
    private var hoveredAnnotationHandle: AnnotationHandle?
    private var mouseLoc: CGPoint?
    private var copiedColorHint: String?
    private var copiedColorHintWorkItem: DispatchWorkItem?
    /// Overlay-local shortcut used to copy the current pixel color; `nil` hides the magnifier hint.
    public var copyColorHotKey: HotKeyCombo? = .defaultCopyColor
    private var trackingArea: NSTrackingArea?

    // Inline text editing
    internal private(set) var textField: NSTextField?
    private var textOrigin: CGPoint?
    private var editingTextIndex: Int?
    private var editingTextColor: RGBA?
    private var editingTextFontSize: CGFloat?
    private var reopenTextInputAfterCommit = false

    private var canInteractWithAnnotations: Bool {
        currentTool != .mosaic
    }

    /// Mosaic tool can still select and drag existing mosaics without moving other annotations.
    private func mosaicIndexForMosaicTool(at point: CGPoint) -> Int? {
        guard currentTool == .mosaic else { return nil }
        if let idx = selectedAnnotationIndex,
           annotations.indices.contains(idx),
           case .mosaic = annotations[idx],
           hitTestSelectedAnnotationHandle(at: point) != nil {
            return idx
        }
        guard let idx = hitTestEditableAnnotationIndex(at: point),
              annotations.indices.contains(idx),
              case .mosaic = annotations[idx] else {
            return nil
        }
        return idx
    }

    private var selectionScaleX: CGFloat {
        guard !lockedSelection.isEmpty else { return display.effectiveScaleX }
        return croppedBase.map { CGFloat($0.width) / max(1, lockedSelection.width) } ?? display.effectiveScaleX
    }

    private var selectionScaleY: CGFloat {
        guard !lockedSelection.isEmpty else { return display.effectiveScaleY }
        return croppedBase.map { CGFloat($0.height) / max(1, lockedSelection.height) } ?? display.effectiveScaleY
    }

    private var selectionImageBounds: CGRect {
        let imgW = croppedBase.map { CGFloat($0.width) } ?? (lockedSelection.width * display.effectiveScaleX)
        let imgH = croppedBase.map { CGFloat($0.height) } ?? (lockedSelection.height * display.effectiveScaleY)
        return CGRect(x: 0, y: 0, width: max(1, imgW), height: max(1, imgH))
    }

    private var isMovingSelection: Bool {
        if case .moving(_, _, let didMove) = lockedDragMode { return didMove }
        return false
    }
    private var isResizingSelection: Bool {
        if case .resizing(_, _, _, let didResize) = lockedDragMode { return didResize }
        return false
    }
    private var isAdjustingSelection: Bool {
        isMovingSelection || isResizingSelection
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override var isOpaque: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Forward display invalidation directly to `canvasView` so the static `backdropView`
    /// renders `display.image` only once when presented and never redraws on mouse move/drag.
    public override var needsDisplay: Bool {
        get { super.needsDisplay || canvasView.needsDisplay }
        set {
            if newValue {
                canvasView.needsDisplay = true
            } else {
                super.needsDisplay = false
            }
        }
    }

    public override func setNeedsDisplay(_ invalidRect: NSRect) {
        canvasView.setNeedsDisplay(invalidRect)
    }

    internal var backdropDrawCountForTesting: Int { backdropView.drawCount }
    internal var canvasDrawCountForTesting: Int { canvasView.drawCount }

    public init(display: DisplayInfo) {
        self.display = display
        let size = NSSize(width: display.frameCG.width, height: display.frameCG.height)
        let fullBounds = NSRect(origin: .zero, size: size)
        self.backdropView = OverlayBackdropView(frame: fullBounds, image: display.image)
        self.canvasView = OverlayCanvasView(frame: fullBounds)
        self.stepGhostView = StepGhostView(frame: .zero)
        super.init(frame: fullBounds)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        canvasView.owner = self
        stepGhostView.isHidden = true

        backdropView.autoresizingMask = [.width, .height]
        canvasView.autoresizingMask = [.width, .height]
        addSubview(backdropView)
        addSubview(canvasView)
        addSubview(stepGhostView)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func invalidateEditCaches() {
        editBaseImage = nil
        editBaseIndex = nil
        editHasMosaicAbove = false
        textEditBaseImage = nil
        textEditBaseIndex = nil
    }

    private func prepareEditCache(for index: Int) {
        guard let base = croppedBase, annotations.indices.contains(index) else {
            invalidateEditCaches()
            return
        }
        editBaseIndex = index
        editHasMosaicAbove = annotations[(index + 1)...].contains {
            if case .mosaic = $0 { return true }
            return false
        }
        if index > 0 {
            editBaseImage = AnnotationRenderer.render(base: base, annotations: Array(annotations[0..<index]))
        } else {
            editBaseImage = nil
        }
    }

    /// Returns the committed selection image with all current annotations baked in,
    /// reusing the cached bitmap when already clean so export/save avoids redundant re-renders.
    internal func renderedCommittedImage() -> CGImage? {
        guard let base = croppedBase else { return nil }
        if annotations.isEmpty {
            return base
        }
        if !committedDirty, let cached = committedImage {
            return cached
        }
        let rendered = AnnotationRenderer.render(base: base, annotations: annotations)
        committedImage = rendered
        committedDirty = false
        return rendered
    }

    /// Keep the overlay uniformly dimmed on open until the user actually moves the pointer away from `initialPoint`.
    public func armHoverAfterPointerMotion(from initialPoint: CGPoint) {
        awaitingInitialHoverMotionFrom = initialPoint
        clearHover()
        // Show the crosshair loupe immediately at the current pointer; hover highlight still waits for motion.
        if bounds.contains(initialPoint) {
            mouseLoc = initialPoint
            needsDisplay = true
        }
    }

    public func clearHover(disarmInitialWait: Bool = false) {
        if disarmInitialWait {
            awaitingInitialHoverMotionFrom = nil
        }
        let hadHover = hoveredWindowRect != nil || pendingWindowRect != nil
        hoveredWindowRect = nil
        pendingWindowRect = nil
        if hadHover {
            needsDisplay = true
        }
    }

    /// Compute the front-most selectable window rect (or full-display fallback) at a display-local view point.
    public func detectedWindowRect(at point: CGPoint) -> CGRect? {
        guard bounds.contains(point),
              bounds.width >= Self.minSelectionSize,
              bounds.height >= Self.minSelectionSize else {
            return nil
        }
        return WindowDetector.hitTest(
            atViewPoint: point,
            displayFrameCG: display.frameCG,
            windows: display.windows,
            minSize: Self.minSelectionSize
        )
    }

    public func clearSelection() {
        cancelTextInput()
        clearAnnotationSelectionState()
        dragging = false
        isFreeformDragging = false
        dragStart = nil
        hoveredWindowRect = nil
        pendingWindowRect = nil
        awaitingInitialHoverMotionFrom = nil
        lockedDragMode = .none
        liveAnnotation = nil
        livePenPoints.removeAll()
        selectionRect = .zero
        lockedSelection = .zero
        croppedBase = nil
        committedImage = nil
        committedDirty = true
        invalidateEditCaches()
        isLocked = false
        updateStepGhost()
    }

    public func deselectArrow() {
        clearAnnotationSelectionState()
    }

    public func deselectAnnotation() {
        clearAnnotationSelectionState()
    }

    private func clearAnnotationSelectionState() {
        let hadState = selectedAnnotationIndex != nil
            || editingAnnotationIndex != nil
            || hoveredAnnotationHandle != nil
            || annotationDragMode != .none
        selectedAnnotationIndex = nil
        editingAnnotationIndex = nil
        hoveredAnnotationHandle = nil
        annotationDragMode = .none
        editBaseImage = nil
        editBaseIndex = nil
        editHasMosaicAbove = false
        if hadState {
            needsDisplay = true
        }
    }

    private func validateSelectedAnnotationIndex() {
        if let idx = selectedAnnotationIndex {
            if !annotations.indices.contains(idx) || !annotations[idx].isEditable {
                selectedAnnotationIndex = nil
            }
        }
        if selectedAnnotationIndex == nil {
            hoveredAnnotationHandle = nil
            if editingAnnotationIndex != nil {
                editingAnnotationIndex = nil
                annotationDragMode = .none
            }
        }
        if let textIdx = editingTextIndex,
           (!annotations.indices.contains(textIdx) || {
               if case .text = annotations[textIdx] { return false }
               return true
           }()) {
            cancelTextInput()
        }
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    public override func resetCursorRects() {
        // Cursor is dynamically managed via tracking area + cursorUpdate/mouseMoved so 8-way resize
        // handles and interior move/annotate cursors transition smoothly without cursorRect flicker.
        refreshCursorAtCurrentMouseLocation()
    }

    public override func cursorUpdate(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if bounds.contains(p) {
            mouseLoc = p
            if !isLocked { needsDisplay = true }
        }
        updateCursor(at: p)
    }

    /// Hit-test a view point against the currently locked selection's resize handles, border edges, and interior.
    public func hitTestSelection(at point: CGPoint) -> SelectionHitTarget? {
        guard isLocked, !lockedSelection.isEmpty else { return nil }
        let innerTol: CGFloat = currentTool == nil ? 6 : 4
        return selectionHitTarget(
            at: point,
            for: lockedSelection,
            handleRadius: 9,
            outerEdgeTolerance: 9,
            innerEdgeTolerance: innerTol
        )
    }

    private func isPointOverInteractiveSubview(_ point: CGPoint) -> Bool {
        for sub in subviews where !sub.isHidden {
            if sub === backdropView || sub === canvasView || sub === stepGhostView { continue }
            if sub.frame.contains(point) { return true }
        }
        return false
    }

    private func refreshCursorAtCurrentMouseLocation() {
        guard let win = window else { return }
        let winPoint = win.mouseLocationOutsideOfEventStream
        let viewPoint = convert(winPoint, from: nil)
        if bounds.contains(viewPoint) {
            mouseLoc = viewPoint
            updateCursor(at: viewPoint)
        }
    }

    private func updateCursor(at point: CGPoint) {
        lastHoveredEditableAnnotation = false
        if isOtherDisplayLocked {
            NSCursor.arrow.set()
            return
        }
        if !isLocked {
            NSCursor.crosshair.set()
            return
        }
        switch lockedDragMode {
        case .moving:
            NSCursor.closedHand.set()
            return
        case .resizing(let handle, _, _, _):
            ResizeCursors.cursor(for: handle).set()
            return
        case .annotating:
            switch annotationDragMode {
            case .movingBody:
                NSCursor.closedHand.set()
            case .resizingShape(_, let handle, _, _, _):
                ResizeCursors.cursor(for: handle).set()
            case .draggingArrowHandle:
                NSCursor.pointingHand.set()
            default:
                NSCursor.crosshair.set()
            }
            return
        case .none:
            break
        }

        if let tf = textField, !tf.isHidden, tf.frame.contains(point) {
            NSCursor.iBeam.set()
            return
        }
        if isPointOverInteractiveSubview(point) {
            NSCursor.arrow.set()
            return
        }

        if (canInteractWithAnnotations || mosaicIndexForMosaicTool(at: point) != nil) && !isTextEditing {
            let newHover = hitTestSelectedAnnotationHandle(at: point)
            if newHover != hoveredAnnotationHandle {
                hoveredAnnotationHandle = newHover
                needsDisplay = true
            }
            if let newHover {
                lastHoveredEditableAnnotation = true
                switch newHover {
                case .arrow:
                    NSCursor.pointingHand.set()
                case .shape(let handle):
                    ResizeCursors.cursor(for: handle).set()
                }
                return
            }
        } else if hoveredAnnotationHandle != nil {
            hoveredAnnotationHandle = nil
            needsDisplay = true
        }

        guard let target = hitTestSelection(at: point) else {
            NSCursor.arrow.set()
            return
        }
        switch target {
        case .inside:
            let hitEditable = (canInteractWithAnnotations && hitTestEditableAnnotationIndex(at: point) != nil)
                || mosaicIndexForMosaicTool(at: point) != nil
            lastHoveredEditableAnnotation = hitEditable
            if hitEditable {
                NSCursor.openHand.set()
                return
            }
            switch currentTool {
            case .none:
                NSCursor.openHand.set()
            case .text:
                NSCursor.iBeam.set()
            default:
                NSCursor.crosshair.set()
            }
        default:
            lastHoveredEditableAnnotation = false
            ResizeCursors.cursor(for: target).set()
        }
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        // Static display image is rendered by GPU-backed `backdropView` and dynamic UI by `canvasView`.
    }

    private func drawCGImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    private func drawAnnotationsInSelection(
        _ list: [Annotation],
        in ctx: CGContext,
        selection sel: CGRect,
        source: CGImage?,
        preferSourceForMosaic: Bool
    ) {
        guard !list.isEmpty else { return }
        let imgBounds = selectionImageBounds
        guard imgBounds.width > 0, imgBounds.height > 0, sel.width > 0, sel.height > 0 else { return }
        ctx.saveGState()
        ctx.clip(to: sel)
        ctx.translateBy(x: sel.minX, y: sel.minY)
        ctx.scaleBy(x: sel.width / imgBounds.width, y: sel.height / imgBounds.height)
        AnnotationRenderer.draw(
            list,
            in: ctx,
            canvasSize: imgBounds.size,
            source: source,
            preferSourceForMosaic: preferSourceForMosaic
        )
        ctx.restoreGState()
    }

    fileprivate func drawOverlayContent(in ctx: CGContext, dirtyRect: NSRect) {
        _ = dirtyRect
        let scale = display.effectiveScaleX

        let isHoverPreview = !isLocked && !isFreeformDragging && hoveredWindowRect != nil
        let sel: CGRect
        if isLocked || isFreeformDragging {
            sel = selectionRect
        } else if let hover = hoveredWindowRect {
            sel = hover
        } else {
            sel = .zero
        }
        let hasSel = sel.width > 0.5 && sel.height > 0.5

        // 1. Dimmed mask outside selection (backdropView shows display.image directly through the cutout).
        if !hasSel && !isLocked {
            ctx.setFillColor(NSColor(calibratedWhite: 0, alpha: 0.42).cgColor)
            ctx.fill(bounds)
        } else if hasSel {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(sel)
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setFillColor(NSColor(calibratedWhite: 0, alpha: 0.42).cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()
        }

        // 2. Layered annotation preview:
        //    - No annotations & no live stroke -> draw nothing (GPU backdropView already shows crisp pixels).
        //    - Live creation/editing -> draw cached static layer + live vectors directly on ctx (zero per-frame bitmap allocs).
        if hasSel, isLocked, let base = croppedBase {
            if isAdjustingSelection {
                // While resizing/moving, keep existing annotations anchored to their screen position, clipped to the live selection.
                if !annotations.isEmpty, let committed = renderedCommittedImage() {
                    ctx.saveGState()
                    ctx.clip(to: sel)
                    drawCGImage(committed, in: lockedSelection, ctx: ctx)
                    ctx.restoreGState()
                }
            } else if let editIdx = editingAnnotationIndex, let live = liveAnnotation, annotations.indices.contains(editIdx) {
                if editBaseIndex != editIdx {
                    prepareEditCache(for: editIdx)
                }
                if editHasMosaicAbove {
                    // Rare case: a mosaic sits above the moved annotation and must re-sample it.
                    var patched = annotations
                    patched[editIdx] = live
                    let composited = AnnotationRenderer.render(base: base, annotations: patched)
                    drawCGImage(composited, in: sel, ctx: ctx)
                } else {
                    if let below = editBaseImage {
                        drawCGImage(below, in: sel, ctx: ctx)
                    }
                    let above = Array(annotations[(editIdx + 1)...])
                    drawAnnotationsInSelection([live] + above, in: ctx, selection: sel, source: editBaseImage ?? base, preferSourceForMosaic: true)
                }
            } else if let textIdx = editingTextIndex, annotations.indices.contains(textIdx) {
                if textEditBaseIndex != textIdx {
                    var withoutEdited = annotations
                    withoutEdited.remove(at: textIdx)
                    textEditBaseImage = withoutEdited.isEmpty ? nil : AnnotationRenderer.render(base: base, annotations: withoutEdited)
                    textEditBaseIndex = textIdx
                }
                if let withoutText = textEditBaseImage {
                    drawCGImage(withoutText, in: sel, ctx: ctx)
                }
            } else {
                let committed: CGImage? = annotations.isEmpty ? nil : renderedCommittedImage()
                if let committed {
                    drawCGImage(committed, in: sel, ctx: ctx)
                }
                if let live = liveAnnotation {
                    if live.isMosaic {
                        // Keep strokes and shapes above the live mosaic preview.
                        drawAnnotationsInSelection([live], in: ctx, selection: sel, source: base, preferSourceForMosaic: true)
                        let overlays = annotations.filter { !$0.isMosaic }
                        drawAnnotationsInSelection(overlays, in: ctx, selection: sel, source: committed ?? base, preferSourceForMosaic: true)
                    } else {
                        drawAnnotationsInSelection([live], in: ctx, selection: sel, source: committed ?? base, preferSourceForMosaic: true)
                    }
                }
            }
        }

        // 3. Selection border (widened, clamped inside display bounds so edge-touching / full-screen borders stay visible) + 8 resize handles.
        if hasSel {
            let bw = Self.selectionBorderWidth
            let halfBW = bw / 2
            let rawBorder = sel.insetBy(dx: -halfBW, dy: -halfBW)
            let bMinX = max(bounds.minX + halfBW, rawBorder.minX)
            let bMinY = max(bounds.minY + halfBW, rawBorder.minY)
            let bMaxX = min(bounds.maxX - halfBW, rawBorder.maxX)
            let bMaxY = min(bounds.maxY - halfBW, rawBorder.maxY)
            let borderRect = CGRect(
                x: bMinX,
                y: bMinY,
                width: max(0, bMaxX - bMinX),
                height: max(0, bMaxY - bMinY)
            )
            let borderColor = NSColor(calibratedRed: 0.1, green: 0.55, blue: 1.0, alpha: 1).cgColor

            ctx.saveGState()
            ctx.setStrokeColor(borderColor)
            ctx.setLineWidth(bw)
            ctx.stroke(borderRect)

            if isLocked {
                let hs = Self.handleSize
                var pts: [CGPoint] = [
                    CGPoint(x: borderRect.minX, y: borderRect.minY),
                    CGPoint(x: borderRect.maxX, y: borderRect.minY),
                    CGPoint(x: borderRect.maxX, y: borderRect.maxY),
                    CGPoint(x: borderRect.minX, y: borderRect.maxY)
                ]
                if sel.width >= 32 {
                    pts.append(CGPoint(x: borderRect.midX, y: borderRect.minY))
                    pts.append(CGPoint(x: borderRect.midX, y: borderRect.maxY))
                }
                if sel.height >= 32 {
                    pts.append(CGPoint(x: borderRect.minX, y: borderRect.midY))
                    pts.append(CGPoint(x: borderRect.maxX, y: borderRect.midY))
                }
                for p in pts {
                    let r = CGRect(x: p.x - hs / 2, y: p.y - hs / 2, width: hs, height: hs)
                    let handlePath = CGPath(roundedRect: r, cornerWidth: 2, cornerHeight: 2, transform: nil)
                    ctx.addPath(handlePath)
                    ctx.setFillColor(NSColor.white.cgColor)
                    ctx.fillPath()
                    ctx.addPath(handlePath)
                    ctx.setStrokeColor(borderColor)
                    ctx.setLineWidth(2)
                    ctx.strokePath()
                }
            }
            ctx.restoreGState()
        }

        // 3.5 Selected annotation handles / selection outline (interactive overlay only, never exported).
        if hasSel, isLocked, !isAdjustingSelection, !isTextEditing, let selected = activeSelectedAnnotation() {
            drawSelectedAnnotationOverlay(selected, in: ctx)
        }

        // Live mosaic box selection uses the current color border while dragging.
        if hasSel, isLocked, !isAdjustingSelection, !isTextEditing,
           editingAnnotationIndex == nil,
           let live = liveAnnotation,
           case .mosaic(let rect, _) = live {
            drawMosaicLiveBorder(rect: viewRect(forSelectionPixelRect: rect), in: ctx)
        }

        // 4. Size badge while hovering a detected window, dragging initial selection, or adjusting locked selection.
        if hasSel && (isHoverPreview || (isFreeformDragging && !isLocked) || (isLocked && isAdjustingSelection)) {
            let pxs = Int((sel.width * scale).rounded())
            let pys = Int((sel.height * display.effectiveScaleY).rounded())
            if isLocked || isHoverPreview {
                // Place badge above selection (or tucked inside top-left when near top edge / full screen).
                let canPlaceAbove = sel.minY >= 30
                if canPlaceAbove {
                    drawBadge(text: "\(pxs) × \(pys)", at: CGPoint(x: sel.minX, y: sel.minY - 6), alignAbove: true)
                } else {
                    drawBadge(text: "\(pxs) × \(pys)", at: CGPoint(x: sel.minX + 6, y: sel.minY + 6), alignAbove: false)
                }
            } else {
                let above = sel.maxY + 30 > bounds.height
                drawBadge(text: "\(pxs) × \(pys)", at: CGPoint(x: sel.minX, y: above ? sel.minY : sel.maxY + 8), alignAbove: above)
            }
        }

        // 5. Magnifier follows the crosshair during selection, freeform drag, and locked resize.
        if shouldShowMagnifier, let m = mouseLoc {
            drawMagnifier(at: m, in: ctx)
        }

        if let hint = copiedColorHint {
            let anchor = mouseLoc ?? CGPoint(x: bounds.midX, y: bounds.midY)
            drawBadge(text: "已复制 \(hint)", at: CGPoint(x: anchor.x + 18, y: anchor.y + 18), alignAbove: false)
        }
    }

    /// HEX color of the frozen screenshot pixel currently under the pointer.
    public func currentPointerHexColor() -> String? {
        guard let m = mouseLoc else { return nil }
        let px = Int((m.x * display.effectiveScaleX).rounded(.down))
        let py = Int((m.y * display.effectiveScaleY).rounded(.down))
        return hexColor(at: CGPoint(x: px, y: py), in: display.image)
    }

    /// Small magnifier hint such as `s 复制`, following the configured shortcut.
    public func copyColorShortcutHint() -> String? {
        guard let copyColorHotKey else { return nil }
        return "\(copyColorHotKey.displayString.lowercased()) 复制"
    }

    public func showCopiedColorHint(_ hex: String) {
        copiedColorHint = hex
        needsDisplay = true
        copiedColorHintWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.copiedColorHint = nil
            self?.needsDisplay = true
        }
        copiedColorHintWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func drawBadge(text: String, at p: CGPoint, alignAbove: Bool) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        var origin = p
        origin.x = min(max(p.x, 4), max(4, bounds.width - size.width - 14))
        if alignAbove { origin.y = max(4, p.y - size.height - 8) }
        let rect = CGRect(x: origin.x, y: origin.y, width: size.width + 10, height: size.height + 6)
        NSColor(calibratedWhite: 0.1, alpha: 0.82).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        str.draw(at: CGPoint(x: origin.x + 5, y: origin.y + 3))
    }

    /// True while the crosshair selection loupe should follow the pointer.
    public var shouldShowMagnifier: Bool {
        if isOtherDisplayLocked { return false }
        if !isLocked { return mouseLoc != nil }
        return isResizingSelection
    }

    /// Draw an upright 8x pixel magnifier centered on the cursor's pixel without edge stretching.
    public func drawMagnifier(at m: CGPoint, in ctx: CGContext) {
        let boxSize: CGFloat = 110
        let offset: CGFloat = 22
        var origin = CGPoint(x: m.x + offset, y: m.y + offset)
        if origin.x + boxSize > bounds.width - 4 { origin.x = m.x - offset - boxSize }
        let labelReserve: CGFloat = copyColorHotKey == nil ? 24 : 42
        if origin.y + boxSize + labelReserve > bounds.height - 4 { origin.y = m.y - offset - boxSize }
        origin.x = max(4, min(origin.x, bounds.width - boxSize - 4))
        origin.y = max(4, min(origin.y, bounds.height - boxSize - 4))
        let box = CGRect(origin: origin, size: CGSize(width: boxSize, height: boxSize))

        let scaleX = display.effectiveScaleX
        let scaleY = display.effectiveScaleY
        let px = Int((m.x * scaleX).rounded(.down))
        let py = Int((m.y * scaleY).rounded(.down))

        // True ~8x pixel magnification on both 1x and 2x displays; force odd pixel count so center aligns cleanly.
        let zoom: CGFloat = 8
        let rawSrc = Int((boxSize * scaleX / zoom).rounded())
        let srcSize = max(9, rawSrc % 2 == 0 ? rawSrc + 1 : rawSrc)
        let half = srcSize / 2
        let srcRect = CGRect(x: px - half, y: py - half, width: srcSize, height: srcSize)
        let imgBounds = CGRect(x: 0, y: 0, width: display.image.width, height: display.image.height)
        let validSrc = srcRect.intersection(imgBounds)

        ctx.saveGState()
        let clip = CGPath(roundedRect: box, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ctx.addPath(clip)
        ctx.clip()

        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(box)

        if !validSrc.isNull, validSrc.width >= 1, validSrc.height >= 1,
           let cropped = display.image.cropping(to: validSrc) {
            let cellW = box.width / CGFloat(srcSize)
            let cellH = box.height / CGFloat(srcSize)
            let destRect = CGRect(
                x: box.minX + (validSrc.minX - srcRect.minX) * cellW,
                y: box.minY + (validSrc.minY - srcRect.minY) * cellH,
                width: validSrc.width * cellW,
                height: validSrc.height * cellH
            )
            // Flip locally because OverlayView.isFlipped == true so the zoomed image renders upright.
            ctx.saveGState()
            ctx.translateBy(x: destRect.minX, y: destRect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .none
            ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: destRect.width, height: destRect.height))
            ctx.restoreGState()
        }

        // Crosshair center lines
        ctx.setStrokeColor(NSColor(calibratedRed: 1, green: 0.3, blue: 0.3, alpha: 0.9).cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: box.midX, y: box.minY + 4))
        ctx.addLine(to: CGPoint(x: box.midX, y: box.maxY - 4))
        ctx.move(to: CGPoint(x: box.minX + 4, y: box.midY))
        ctx.addLine(to: CGPoint(x: box.maxX - 4, y: box.midY))
        ctx.strokePath()
        ctx.restoreGState()

        // Border
        NSColor.white.setStroke()
        let bp = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
        bp.lineWidth = 1.5
        bp.stroke()

        // Hex + pixel coord label clamped inside bounds
        let hex = hexColor(at: CGPoint(x: px, y: py), in: display.image) ?? "#------"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let str = NSAttributedString(string: "\(hex)  \(px),\(py)", attributes: attrs)
        let s = str.size()
        let hintText = copyColorShortcutHint()
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.88)
        ]
        let hintStr = hintText.map { NSAttributedString(string: $0, attributes: hintAttrs) }
        let hintSize = hintStr?.size() ?? .zero
        let labelW = max(s.width, hintSize.width) + 10
        let labelH = s.height + 4
        let hintH = hintStr == nil ? 0 : hintSize.height + 4
        let stackH = labelH + (hintStr == nil ? 0 : 2 + hintH)
        let labelX = max(4, min(box.minX, bounds.width - labelW - 4))
        let labelY = (box.maxY + 4 + stackH <= bounds.height - 4)
            ? (box.maxY + 4)
            : max(4, box.minY - 4 - stackH)
        let labelRect = CGRect(x: labelX, y: labelY, width: labelW, height: labelH)
        NSColor(calibratedWhite: 0.1, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: labelRect, xRadius: 4, yRadius: 4).fill()
        str.draw(at: CGPoint(x: labelRect.minX + 5, y: labelRect.minY + 2))
        if let hintStr {
            let hintRect = CGRect(x: labelX, y: labelRect.maxY + 2, width: labelW, height: hintH)
            NSColor(calibratedWhite: 0.1, alpha: 0.85).setFill()
            NSBezierPath(roundedRect: hintRect, xRadius: 4, yRadius: 4).fill()
            hintStr.draw(at: CGPoint(x: hintRect.minX + 5, y: hintRect.minY + 2))
        }
    }

    // MARK: - Annotation handles, hit-testing & selection overlay

    private func activeSelectedAnnotation() -> Annotation? {
        guard let idx = selectedAnnotationIndex else { return nil }
        if editingAnnotationIndex == idx, let live = liveAnnotation {
            return live
        }
        guard annotations.indices.contains(idx) else { return nil }
        return annotations[idx]
    }

    private func viewPoint(forSelectionPixel pixelPoint: CGPoint) -> CGPoint {
        let sel = lockedSelection
        guard !sel.isEmpty else { return .zero }
        let sx = max(0.001, selectionScaleX)
        let sy = max(0.001, selectionScaleY)
        return CGPoint(
            x: sel.minX + pixelPoint.x / sx,
            y: sel.minY + pixelPoint.y / sy
        )
    }

    private func viewRect(forSelectionPixelRect pixelRect: CGRect) -> CGRect {
        let sel = lockedSelection
        guard !sel.isEmpty else { return .zero }
        let r = pixelRect.standardized
        let sx = max(0.001, selectionScaleX)
        let sy = max(0.001, selectionScaleY)
        return CGRect(
            x: sel.minX + r.minX / sx,
            y: sel.minY + r.minY / sy,
            width: r.width / sx,
            height: r.height / sy
        )
    }

    private func shapeHandlePoints(for vr: CGRect) -> [(SelectionHitTarget, CGPoint)] {
        var pts: [(SelectionHitTarget, CGPoint)] = [
            (.topLeft, CGPoint(x: vr.minX, y: vr.minY)),
            (.topRight, CGPoint(x: vr.maxX, y: vr.minY)),
            (.bottomRight, CGPoint(x: vr.maxX, y: vr.maxY)),
            (.bottomLeft, CGPoint(x: vr.minX, y: vr.maxY))
        ]
        if vr.width >= 28 {
            pts.append((.top, CGPoint(x: vr.midX, y: vr.minY)))
            pts.append((.bottom, CGPoint(x: vr.midX, y: vr.maxY)))
        }
        if vr.height >= 28 {
            pts.append((.left, CGPoint(x: vr.minX, y: vr.midY)))
            pts.append((.right, CGPoint(x: vr.maxX, y: vr.midY)))
        }
        return pts
    }

    private func hitTestArrowHandle(from: CGPoint, to: CGPoint, at viewPt: CGPoint) -> ArrowHandle? {
        let startV = viewPoint(forSelectionPixel: from)
        let endV = viewPoint(forSelectionPixel: to)
        let dStart = hypot(viewPt.x - startV.x, viewPt.y - startV.y)
        let dEnd = hypot(viewPt.x - endV.x, viewPt.y - endV.y)
        let r = Self.arrowHandleHitRadius
        if dStart <= r && dEnd <= r {
            return dEnd <= dStart ? .end : .start
        }
        if dEnd <= r { return .end }
        if dStart <= r { return .start }
        return nil
    }

    private func hitTestShapeHandle(for pixelRect: CGRect, at viewPt: CGPoint) -> SelectionHitTarget? {
        let vr = viewRect(forSelectionPixelRect: pixelRect)
        let r = Self.shapeHandleHitRadius
        var best: (handle: SelectionHitTarget, dist: CGFloat)?
        for (handle, pt) in shapeHandlePoints(for: vr) {
            let d = hypot(viewPt.x - pt.x, viewPt.y - pt.y)
            if d <= r && (best == nil || d < best!.dist) {
                best = (handle, d)
            }
        }
        return best?.handle
    }

    private func hitTestSelectedAnnotationHandle(at viewPt: CGPoint) -> AnnotationHandle? {
        guard let selected = activeSelectedAnnotation() else { return nil }
        switch selected {
        case .arrow(let from, let to, _, _):
            return hitTestArrowHandle(from: from, to: to, at: viewPt).map { .arrow($0) }
        case .rect(let r, _, _), .ellipse(let r, _, _), .mosaic(let r, _):
            return hitTestShapeHandle(for: r, at: viewPt).map { .shape($0) }
        case .pen, .text, .step:
            return nil
        }
    }

    private func hitTestEditableAnnotationIndex(at viewPt: CGPoint) -> Int? {
        guard !lockedSelection.isEmpty else { return nil }
        let px = selectionPixelPoint(for: viewPt, clamped: false)
        let scale = selectionScaleX
        // Non-mosaic annotations are drawn above mosaics, so hit-test them first.
        for idx in annotations.indices.reversed() {
            let ann = annotations[idx]
            guard ann.isEditable, !ann.isMosaic else { continue }
            switch ann {
            case .arrow(let from, let to, _, _):
                if hitTestArrowHandle(from: from, to: to, at: viewPt) != nil {
                    return idx
                }
                if AnnotationRenderer.hitTest(annotation: ann, at: px, tolerance: max(10, 10 * scale)) {
                    return idx
                }
            case .rect, .ellipse, .pen:
                if AnnotationRenderer.hitTest(annotation: ann, at: px, tolerance: max(7, 7 * scale)) {
                    return idx
                }
            case .text:
                if AnnotationRenderer.hitTest(annotation: ann, at: px, tolerance: max(6, 6 * scale)) {
                    return idx
                }
            case .step:
                if AnnotationRenderer.hitTest(annotation: ann, at: px, tolerance: max(4, 4 * scale)) {
                    return idx
                }
            case .mosaic:
                continue
            }
        }
        for idx in annotations.indices.reversed() {
            let ann = annotations[idx]
            guard case .mosaic = ann else { continue }
            if AnnotationRenderer.hitTest(annotation: ann, at: px, tolerance: max(4, 4 * scale)) {
                return idx
            }
        }
        return nil
    }

    /// Reposition/toggle the lightweight step-badge ghost layer without redrawing the full-screen canvas.
    private func updateStepGhost() {
        guard isLocked, !lockedSelection.isEmpty,
              currentTool == .step,
              !isAdjustingSelection, !isTextEditing,
              case .none = lockedDragMode, annotationDragMode == .none,
              let m = mouseLoc,
              !isPointOverInteractiveSubview(m),
              hitTestSelection(at: m) == .inside,
              !lastHoveredEditableAnnotation else {
            if !stepGhostView.isHidden {
                stepGhostView.isHidden = true
            }
            return
        }

        let diameterPx = currentStepDiameterPx
        let rawPx = selectionPixelPoint(for: m)
        let clampedPx = AnnotationRenderer.clampedStepCenter(rawPx, diameter: diameterPx, in: selectionImageBounds)
        let centerView = viewPoint(forSelectionPixel: clampedPx)
        let diameterView = diameterPx / max(0.001, selectionScaleX)
        let boxSide = ceil(diameterView) + 6

        stepGhostView.configure(number: nextStepNumber, color: currentColor, diameterView: diameterView)
        stepGhostView.frame = CGRect(
            x: centerView.x - boxSide * 0.5,
            y: centerView.y - boxSide * 0.5,
            width: boxSide,
            height: boxSide
        )
        if stepGhostView.isHidden {
            stepGhostView.isHidden = false
        }
    }

    private func drawSelectedAnnotationOverlay(_ annotation: Annotation, in ctx: CGContext) {
        switch annotation {
        case .arrow(let from, let to, _, _):
            let startPt = viewPoint(forSelectionPixel: from)
            let endPt = viewPoint(forSelectionPixel: to)
            drawArrowEndpointHandles(start: startPt, end: endPt, in: ctx)
        case .rect(let r, _, _):
            let vr = viewRect(forSelectionPixelRect: r)
            drawShapeSelectionOverlay(rect: vr, dashed: false, in: ctx)
        case .ellipse(let r, _, _):
            let vr = viewRect(forSelectionPixelRect: r)
            drawShapeSelectionOverlay(rect: vr, dashed: true, in: ctx)
        case .pen(let points, _, let lw):
            let bbox = AnnotationRenderer.penBoundingRect(points: points, lineWidth: lw)
            let vr = viewRect(forSelectionPixelRect: bbox).insetBy(dx: -3, dy: -3)
            drawDashedSelectionBox(vr, in: ctx)
        case .text(let string, let origin, _, let fontSize):
            let bbox = AnnotationRenderer.textBoundingRect(string: string, origin: origin, fontSize: fontSize)
            let vr = viewRect(forSelectionPixelRect: bbox).insetBy(dx: -4, dy: -2)
            drawDashedSelectionBox(vr, in: ctx)
        case .step(_, let center, _, let diameter):
            let bbox = AnnotationRenderer.stepBoundingRect(center: center, diameter: diameter)
            let vr = viewRect(forSelectionPixelRect: bbox).insetBy(dx: -3, dy: -3)
            drawDashedSelectionCircle(vr, in: ctx)
        case .mosaic(let r, _):
            let vr = viewRect(forSelectionPixelRect: r)
            drawMosaicSelectionOverlay(rect: vr, in: ctx)
        }
    }

    private func drawDashedSelectionBox(_ rect: CGRect, in ctx: CGContext) {
        let accent = NSColor(calibratedRed: 0.1, green: 0.55, blue: 1.0, alpha: 0.95).cgColor
        ctx.saveGState()
        ctx.setStrokeColor(accent)
        ctx.setLineWidth(1.25)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.stroke(rect)
        ctx.restoreGState()
    }

    private func drawDashedSelectionCircle(_ rect: CGRect, in ctx: CGContext) {
        let accent = NSColor(calibratedRed: 0.1, green: 0.55, blue: 1.0, alpha: 0.95).cgColor
        ctx.saveGState()
        ctx.setStrokeColor(accent)
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.strokeEllipse(in: rect)
        ctx.restoreGState()
    }

    private func drawMosaicLiveBorder(rect vr: CGRect, in ctx: CGContext) {
        let border = RGBA(r: currentColor.r, g: currentColor.g, b: currentColor.b, a: currentColor.a * 0.3)
        ctx.saveGState()
        ctx.setStrokeColor(border.cgColor)
        ctx.setLineWidth(2.0)
        ctx.stroke(vr)
        ctx.restoreGState()
    }

    private func drawMosaicSelectionOverlay(rect vr: CGRect, in ctx: CGContext) {
        drawMosaicLiveBorder(rect: vr, in: ctx)

        for (handle, pt) in shapeHandlePoints(for: vr) {
            let isActive: Bool
            switch annotationDragMode {
            case .resizingShape(_, let h, _, _, _) where h == handle:
                isActive = true
            default:
                isActive = (hoveredAnnotationHandle == .shape(handle))
            }
            drawCircularHandle(at: pt, active: isActive, in: ctx)
        }
    }

    private func drawShapeSelectionOverlay(rect vr: CGRect, dashed: Bool, in ctx: CGContext) {
        let accent = NSColor(calibratedRed: 0.1, green: 0.55, blue: 1.0, alpha: 0.95).cgColor
        ctx.saveGState()
        ctx.setStrokeColor(accent)
        ctx.setLineWidth(1.0)
        if dashed {
            ctx.setLineDash(phase: 0, lengths: [4, 3])
        }
        ctx.stroke(vr)
        ctx.restoreGState()

        for (handle, pt) in shapeHandlePoints(for: vr) {
            let isActive: Bool
            switch annotationDragMode {
            case .resizingShape(_, let h, _, _, _) where h == handle:
                isActive = true
            default:
                isActive = (hoveredAnnotationHandle == .shape(handle))
            }
            drawCircularHandle(at: pt, active: isActive, in: ctx)
        }
    }

    private func drawArrowEndpointHandles(start: CGPoint, end: CGPoint, in ctx: CGContext) {
        let items: [(CGPoint, ArrowHandle)] = [(start, .start), (end, .end)]
        for (pt, handle) in items {
            let isActive: Bool
            switch annotationDragMode {
            case .draggingArrowHandle(_, let h, _, _, _, _) where h == handle:
                isActive = true
            default:
                isActive = (hoveredAnnotationHandle == .arrow(handle))
            }
            drawCircularHandle(at: pt, active: isActive, in: ctx)
        }
    }

    private func drawCircularHandle(at pt: CGPoint, active: Bool, in ctx: CGContext) {
        let accent = NSColor(calibratedRed: 0.1, green: 0.55, blue: 1.0, alpha: 1).cgColor
        let shadow = NSColor(calibratedWhite: 0, alpha: 0.28).cgColor
        let r: CGFloat = active ? 6.0 : 5.0

        ctx.saveGState()
        let shadowRect = CGRect(x: pt.x - r - 1.2, y: pt.y - r - 1.2, width: (r + 1.2) * 2, height: (r + 1.2) * 2)
        ctx.setFillColor(shadow)
        ctx.fillEllipse(in: shadowRect)

        let rect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: rect)
        ctx.setStrokeColor(accent)
        ctx.setLineWidth(1.75)
        ctx.strokeEllipse(in: rect)
        ctx.restoreGState()
    }

    @discardableResult
    public func deleteSelectedAnnotationIfNeeded() -> Bool {
        guard isLocked, !isTextEditing,
              let idx = selectedAnnotationIndex, annotations.indices.contains(idx) else {
            return false
        }
        clearAnnotationSelectionState()
        onAnnotationRemoved?(idx)
        return true
    }

    @discardableResult
    public func deleteSelectedArrowIfNeeded() -> Bool {
        guard selectedArrowIndex != nil else { return false }
        return deleteSelectedAnnotationIfNeeded()
    }

    // MARK: - Mouse events

    public override func mouseEntered(with event: NSEvent) {
        // Do NOT activate hover-window detection on `mouseEntered`: AppKit synthesizes a `mouseEntered`
        // event right when a newly shown overlay panel appears under a stationary cursor (often with
        // locationInWindow == (0, 0)), which would prematurely highlight full screen instead of keeping
        // the initial dimmed waiting state. Real pointer motion always delivers `mouseMoved`.
        let p = convert(event.locationInWindow, from: nil)
        updateCursor(at: p)
    }

    public override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        handleMouseMoved(to: p)
    }

    public override func mouseExited(with event: NSEvent) {
        handleMouseExited()
    }

    public func handleMouseMoved(to p: CGPoint) {
        mouseLoc = p
        updateCursor(at: p)
        if isLocked {
            if isResizingSelection {
                needsDisplay = true
            }
            if currentTool == .step {
                updateStepGhost()
            }
            return
        }
        if isOtherDisplayLocked {
            clearHover()
            return
        }
        if dragging {
            if isFreeformDragging { needsDisplay = true }
            return
        }
        // Keep the crosshair magnifier, coordinates, and pixel color in sync with pointer motion.
        needsDisplay = true
        if let initialOrigin = awaitingInitialHoverMotionFrom {
            if hypot(p.x - initialOrigin.x, p.y - initialOrigin.y) < Self.initialHoverActivationDistance {
                return
            }
            awaitingInitialHoverMotionFrom = nil
        }
        let nextHover = detectedWindowRect(at: p)
        if hoveredWindowRect != nextHover {
            if nextHover != nil {
                onHoverActivated?()
            }
            hoveredWindowRect = nextHover
        }
    }

    public func handleMouseExited() {
        mouseLoc = nil
        if isLocked && currentTool == .step {
            updateStepGhost()
        } else if !isLocked && !dragging {
            clearHover()
        }
    }

    public override func mouseDown(with event: NSEvent) {
        // Ensure this display's panel becomes key so keyboard / inline text works on secondary monitors.
        window?.makeKey()
        if !isTextEditing {
            window?.makeFirstResponder(self)
        }
        let p = convert(event.locationInWindow, from: nil)
        handleMouseDown(at: p, clickCount: event.clickCount)
    }

    public override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        handleMouseDragged(to: p)
    }

    public override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        handleMouseUp(at: p)
    }

    public func handleMouseDown(at p: CGPoint, clickCount: Int = 1) {
        if isOtherDisplayLocked { return }

        if isLocked {
            if isTextEditing {
                // Commit first, then keep handling this click so the next text can start immediately.
                commitInlineTextIfNeeded()
            }

            // Selected annotation handles take priority even when sitting on/slightly outside the selection edge.
            if (canInteractWithAnnotations || mosaicIndexForMosaicTool(at: p) != nil),
               let handle = hitTestSelectedAnnotationHandle(at: p),
               let idx = selectedAnnotationIndex,
               annotations.indices.contains(idx) {
                lockedDragMode = .annotating(startPoint: p)
                beginSelectedAnnotationHandleDrag(index: idx, handle: handle, at: p)
                updateCursor(at: p)
                return
            }

            guard let target = hitTestSelection(at: p) else {
                clearAnnotationSelectionState()
                updateCursor(at: p)
                return
            }

            if target.isResizeHandle {
                mouseLoc = p
                lockedDragMode = .resizing(handle: target, initialRect: lockedSelection, startPoint: p, didResize: false)
                updateCursor(at: p)
                needsDisplay = true
                return
            }

            // Inside locked selection: double-clicking an existing text annotation edits it;
            // rapid clicks with the step tool keep placing consecutive badges instead of copying;
            // otherwise double-click copies.
            if clickCount == 2 && currentTool != .step {
                if canInteractWithAnnotations,
                   let idx = hitTestEditableAnnotationIndex(at: p),
                   case .text = annotations[idx] {
                    beginEditingExistingText(at: idx)
                    updateCursor(at: p)
                    return
                }
                onCopy?()
                return
            }

            // Single-click on an existing editable annotation selects & starts dragging it.
            if canInteractWithAnnotations,
               let idx = hitTestEditableAnnotationIndex(at: p) {
                lockedDragMode = .annotating(startPoint: p)
                beginExistingAnnotationDrag(index: idx, at: p)
                updateCursor(at: p)
                return
            }

            if let idx = mosaicIndexForMosaicTool(at: p) {
                lockedDragMode = .annotating(startPoint: p)
                beginExistingAnnotationDrag(index: idx, at: p)
                updateCursor(at: p)
                return
            }

            // Empty space (or mosaic tool): deselect any selected annotation and create new annotation or move selection.
            clearAnnotationSelectionState()
            if let tool = currentTool {
                handleLockedAnnotationCreationMouseDown(at: p, tool: tool)
            } else {
                mouseLoc = p
                lockedDragMode = .moving(initialRect: lockedSelection, startPoint: p, didMove: false)
                updateCursor(at: p)
                needsDisplay = true
            }
            return
        }

        // WYSIWYG: only allow single-click locking when a window is already visibly highlighted by hover.
        let candidate = hoveredWindowRect
        dragStart = p
        dragging = true
        isFreeformDragging = false
        pendingWindowRect = candidate
        mouseLoc = p
        selectionRect = .zero
        if candidate != nil {
            onHoverActivated?()
        }
        needsDisplay = true
    }

    public func handleMouseDragged(to p: CGPoint) {
        if isOtherDisplayLocked { return }
        mouseLoc = p
        if isLocked {
            switch lockedDragMode {
            case .none:
                break
            case .moving(let initialRect, let startPoint, let didMove):
                let delta = CGSize(width: p.x - startPoint.x, height: p.y - startPoint.y)
                let moved = didMove || hypot(delta.width, delta.height) >= 1
                lockedDragMode = .moving(initialRect: initialRect, startPoint: startPoint, didMove: moved)
                if moved {
                    let newRect = movedSelectionRect(from: initialRect, delta: delta, in: bounds)
                    selectionRect = newRect
                    onSelectionChanging?(newRect)
                }
                updateCursor(at: p)
                needsDisplay = true
            case .resizing(let handle, let initialRect, let startPoint, let didResize):
                let delta = CGSize(width: p.x - startPoint.x, height: p.y - startPoint.y)
                let resized = didResize || hypot(delta.width, delta.height) >= 1
                lockedDragMode = .resizing(handle: handle, initialRect: initialRect, startPoint: startPoint, didResize: resized)
                if resized {
                    let newRect = resizedSelectionRect(
                        from: initialRect,
                        handle: handle,
                        delta: delta,
                        minSize: Self.minSelectionSize,
                        in: bounds
                    )
                    selectionRect = newRect
                    onSelectionChanging?(newRect)
                }
                updateCursor(at: p)
                needsDisplay = true
            case .annotating(let startPoint):
                handleLockedAnnotationMouseDragged(from: startPoint, to: p)
            }
            return
        }
        guard let start = dragStart else { return }
        if !isFreeformDragging {
            if hypot(p.x - start.x, p.y - start.y) < Self.dragThreshold {
                return
            }
            isFreeformDragging = true
            awaitingInitialHoverMotionFrom = nil
            hoveredWindowRect = nil
            pendingWindowRect = nil
        }
        let r = normalizedDragRect(from: start, to: p).intersection(bounds)
        selectionRect = r.isNull ? .zero : r
        needsDisplay = true
    }

    public func handleMouseUp(at p: CGPoint) {
        if isOtherDisplayLocked { return }
        mouseLoc = p
        if isLocked {
            let mode = lockedDragMode
            lockedDragMode = .none
            switch mode {
            case .none:
                break
            case .moving(let initialRect, let startPoint, let didMove):
                let delta = CGSize(width: p.x - startPoint.x, height: p.y - startPoint.y)
                if didMove || hypot(delta.width, delta.height) >= 1 {
                    let raw = movedSelectionRect(from: initialRect, delta: delta, in: bounds)
                    let aligned = pixelAlignedMovedRect(
                        raw,
                        scaleX: display.effectiveScaleX,
                        scaleY: display.effectiveScaleY,
                        in: bounds
                    )
                    commitAdjustedSelection(aligned)
                } else {
                    selectionRect = lockedSelection
                }
                updateCursor(at: p)
                needsDisplay = true
            case .resizing(let handle, let initialRect, let startPoint, let didResize):
                let delta = CGSize(width: p.x - startPoint.x, height: p.y - startPoint.y)
                if didResize || hypot(delta.width, delta.height) >= 1 {
                    let raw = resizedSelectionRect(
                        from: initialRect,
                        handle: handle,
                        delta: delta,
                        minSize: Self.minSelectionSize,
                        in: bounds
                    )
                    let aligned = pixelAlignedResizedRect(
                        raw,
                        scaleX: display.effectiveScaleX,
                        scaleY: display.effectiveScaleY,
                        minSize: Self.minSelectionSize,
                        in: bounds
                    )
                    commitAdjustedSelection(aligned)
                } else {
                    selectionRect = lockedSelection
                }
                updateCursor(at: p)
                needsDisplay = true
            case .annotating(let startPoint):
                handleLockedAnnotationMouseUp(from: startPoint, to: p)
                updateCursor(at: p)
            }
            return
        }
        guard dragging, let start = dragStart else { return }
        let wasFreeform = isFreeformDragging || hypot(p.x - start.x, p.y - start.y) >= Self.dragThreshold
        let candidateWindow = pendingWindowRect
        dragging = false
        isFreeformDragging = false
        dragStart = nil
        pendingWindowRect = nil

        if wasFreeform {
            awaitingInitialHoverMotionFrom = nil
            let raw = normalizedDragRect(from: start, to: p).intersection(bounds)
            if raw.isNull || raw.width < Self.minSelectionSize || raw.height < Self.minSelectionSize {
                selectionRect = .zero
                hoveredWindowRect = detectedWindowRect(at: p)
                needsDisplay = true
                return
            }
            if !lockSelection(rawRect: raw, cursorPoint: p) {
                selectionRect = .zero
                hoveredWindowRect = detectedWindowRect(at: p)
                needsDisplay = true
            }
            return
        }

        // Ignore stationary clicks before hover preview has been activated.
        guard let targetRect = candidateWindow else {
            selectionRect = .zero
            needsDisplay = true
            return
        }

        if !lockSelection(rawRect: targetRect, cursorPoint: p) {
            selectionRect = .zero
            hoveredWindowRect = detectedWindowRect(at: p)
            needsDisplay = true
            return
        }
    }

    @discardableResult
    private func lockSelection(rawRect: CGRect, cursorPoint: CGPoint) -> Bool {
        let aligned = pixelAlignedViewRect(rawRect, scale: display.effectiveScaleX, in: bounds)
        let cropRect = CGRect(
            x: aligned.origin.x * display.effectiveScaleX,
            y: aligned.origin.y * display.effectiveScaleY,
            width: aligned.width * display.effectiveScaleX,
            height: aligned.height * display.effectiveScaleY
        )
        guard !aligned.isNull, aligned.width >= Self.minSelectionSize, aligned.height >= Self.minSelectionSize,
              let cropped = AnnotationRenderer.crop(display.image, to: cropRect) else {
            return false
        }
        hoveredWindowRect = nil
        pendingWindowRect = nil
        selectionRect = aligned
        lockedSelection = aligned
        croppedBase = cropped
        committedImage = nil
        committedDirty = true
        invalidateEditCaches()
        isLocked = true
        onSelectionLocked?(aligned)
        updateCursor(at: cursorPoint)
        updateStepGhost()
        return true
    }

    private func commitAdjustedSelection(_ aligned: CGRect) {
        let scaleX = display.effectiveScaleX
        let scaleY = display.effectiveScaleY
        let cropRect = CGRect(
            x: aligned.origin.x * scaleX,
            y: aligned.origin.y * scaleY,
            width: aligned.width * scaleX,
            height: aligned.height * scaleY
        )
        guard !aligned.isNull,
              aligned.width >= Self.minSelectionSize,
              aligned.height >= Self.minSelectionSize,
              let cropped = AnnotationRenderer.crop(display.image, to: cropRect) else {
            selectionRect = lockedSelection
            onSelectionChanging?(lockedSelection)
            return
        }

        let oldCropOrigin = CGRect(
            x: lockedSelection.origin.x * scaleX,
            y: lockedSelection.origin.y * scaleY,
            width: lockedSelection.width * scaleX,
            height: lockedSelection.height * scaleY
        ).integral.origin
        let newCropOrigin = cropRect.integral.origin
        let annotationDeltaPx = CGPoint(
            x: oldCropOrigin.x - newCropOrigin.x,
            y: oldCropOrigin.y - newCropOrigin.y
        )

        selectionRect = aligned
        lockedSelection = aligned
        croppedBase = cropped
        committedImage = nil
        committedDirty = true
        invalidateEditCaches()
        onSelectionChanged?(aligned, annotationDeltaPx)
        updateStepGhost()
    }

    public override func rightMouseDown(with event: NSEvent) {
        onCancel?()
    }

    // MARK: - Locked annotation creation, move & resize

    private func selectionPixelPoint(for viewPoint: CGPoint, clamped: Bool = true) -> CGPoint {
        let sel = lockedSelection
        let vp = clamped
            ? CGPoint(x: min(max(viewPoint.x, sel.minX), sel.maxX), y: min(max(viewPoint.y, sel.minY), sel.maxY))
            : viewPoint
        return CGPoint(x: (vp.x - sel.minX) * selectionScaleX, y: (vp.y - sel.minY) * selectionScaleY)
    }

    private func beginSelectedAnnotationHandleDrag(index idx: Int, handle: AnnotationHandle, at p: CGPoint) {
        let ann = annotations[idx]
        editingAnnotationIndex = idx
        liveAnnotation = ann
        prepareEditCache(for: idx)
        switch (handle, ann) {
        case (.arrow(let arrowHandle), .arrow(let from, let to, let color, let lw)):
            annotationDragMode = .draggingArrowHandle(
                index: idx,
                handle: arrowHandle,
                originalFrom: from,
                originalTo: to,
                color: color,
                lineWidth: lw
            )
        case (.shape(let resizeHandle), .rect(let r, _, _)),
             (.shape(let resizeHandle), .ellipse(let r, _, _)),
             (.shape(let resizeHandle), .mosaic(let r, _)):
            annotationDragMode = .resizingShape(
                index: idx,
                handle: resizeHandle,
                originalRect: r.standardized,
                grabPixel: selectionPixelPoint(for: p),
                original: ann
            )
        default:
            editingAnnotationIndex = nil
            liveAnnotation = nil
            annotationDragMode = .none
            invalidateEditCaches()
        }
        updateStepGhost()
        needsDisplay = true
    }

    private func beginExistingAnnotationDrag(index idx: Int, at p: CGPoint) {
        let ann = annotations[idx]
        let wasAlreadySelected = (selectedAnnotationIndex == idx)
        selectedAnnotationIndex = idx
        editingAnnotationIndex = idx
        liveAnnotation = ann
        prepareEditCache(for: idx)
        if case let .arrow(from, to, color, lw) = ann,
           let arrowHandle = hitTestArrowHandle(from: from, to: to, at: p) {
            annotationDragMode = .draggingArrowHandle(
                index: idx,
                handle: arrowHandle,
                originalFrom: from,
                originalTo: to,
                color: color,
                lineWidth: lw
            )
        } else {
            annotationDragMode = .movingBody(
                index: idx,
                grabPixel: selectionPixelPoint(for: p),
                original: ann,
                wasAlreadySelected: wasAlreadySelected,
                didMove: false
            )
        }
        updateStepGhost()
        needsDisplay = true
    }

    private func handleLockedAnnotationCreationMouseDown(at p: CGPoint, tool: AnnotationTool) {
        switch tool {
        case .text:
            beginTextInput(at: p)
        case .pen:
            lockedDragMode = .annotating(startPoint: p)
            livePenPoints = [selectionPixelPoint(for: p)]
        case .arrow:
            lockedDragMode = .annotating(startPoint: p)
            annotationDragMode = .creatingArrow(startPixel: selectionPixelPoint(for: p))
        case .rect, .ellipse, .mosaic:
            lockedDragMode = .annotating(startPoint: p)
        case .step:
            lockedDragMode = .annotating(startPoint: p)
            updateStepGhost()
            let diameter = currentStepDiameterPx
            let center = AnnotationRenderer.clampedStepCenter(
                selectionPixelPoint(for: p),
                diameter: diameter,
                in: selectionImageBounds
            )
            liveAnnotation = .step(
                number: nextStepNumber,
                center: center,
                color: currentColor,
                diameter: diameter
            )
            needsDisplay = true
        }
    }

    private func handleLockedAnnotationMouseDragged(from start: CGPoint, to p: CGPoint) {
        guard !lockedSelection.isEmpty else { return }
        if annotationDragMode != .none {
            handleAnnotationManipulationMouseDragged(to: p)
            return
        }
        guard let tool = currentTool else { return }
        let sp = selectionPixelPoint(for: start)
        let ep = selectionPixelPoint(for: p)

        switch tool {
        case .rect:
            liveAnnotation = .rect(normalizedDragRect(from: sp, to: ep), color: currentColor, lineWidth: currentLineWidth)
        case .ellipse:
            liveAnnotation = .ellipse(normalizedDragRect(from: sp, to: ep), color: currentColor, lineWidth: currentLineWidth)
        case .arrow:
            break
        case .pen:
            if let last = livePenPoints.last {
                if hypot(ep.x - last.x, ep.y - last.y) >= 1.5 {
                    livePenPoints.append(ep)
                }
            } else {
                livePenPoints = [sp, ep]
            }
            liveAnnotation = .pen(points: livePenPoints, color: currentColor, lineWidth: currentLineWidth)
        case .mosaic:
            let blockSize = max(8, min(48, currentLineWidth * 4))
            liveAnnotation = .mosaic(rect: normalizedDragRect(from: sp, to: ep), blockSize: blockSize)
        case .text:
            break
        case .step:
            let diameter = currentStepDiameterPx
            let center = AnnotationRenderer.clampedStepCenter(
                ep,
                diameter: diameter,
                in: selectionImageBounds
            )
            liveAnnotation = .step(
                number: nextStepNumber,
                center: center,
                color: currentColor,
                diameter: diameter
            )
        }
        needsDisplay = true
    }

    private func handleAnnotationManipulationMouseDragged(to p: CGPoint) {
        let ep = selectionPixelPoint(for: p)
        let imgBounds = selectionImageBounds

        switch annotationDragMode {
        case .creatingArrow(let sp):
            liveAnnotation = .arrow(from: sp, to: ep, color: currentColor, lineWidth: currentLineWidth)

        case .draggingArrowHandle(_, let handle, let origFrom, let origTo, let color, let lw):
            let newFrom = (handle == .start) ? ep : origFrom
            let newTo = (handle == .end) ? ep : origTo
            if hypot(newTo.x - newFrom.x, newTo.y - newFrom.y) >= 4 {
                liveAnnotation = .arrow(from: newFrom, to: newTo, color: color, lineWidth: lw)
            }

        case .resizingShape(_, let handle, let origRect, let grabPixel, let original):
            let delta = CGSize(width: ep.x - grabPixel.x, height: ep.y - grabPixel.y)
            let minSizePx = max(6, Self.minShapeSizePoints * min(selectionScaleX, selectionScaleY))
            let newRect = resizedSelectionRect(
                from: origRect,
                handle: handle,
                delta: delta,
                minSize: minSizePx,
                in: imgBounds
            )
            switch original {
            case .rect(_, let color, let lw):
                liveAnnotation = .rect(newRect, color: color, lineWidth: lw)
            case .ellipse(_, let color, let lw):
                liveAnnotation = .ellipse(newRect, color: color, lineWidth: lw)
            case .mosaic(_, let blockSize):
                liveAnnotation = .mosaic(rect: newRect, blockSize: blockSize)
            default:
                break
            }

        case .movingBody(let idx, let grabPixel, let original, let wasAlreadySelected, let didMove):
            let rawDelta = CGPoint(x: ep.x - grabPixel.x, y: ep.y - grabPixel.y)
            let moveThresholdPx = max(1.5, 1.5 * selectionScaleX)
            let moved = didMove || hypot(rawDelta.x, rawDelta.y) >= moveThresholdPx
            annotationDragMode = .movingBody(
                index: idx,
                grabPixel: grabPixel,
                original: original,
                wasAlreadySelected: wasAlreadySelected,
                didMove: moved
            )
            if moved {
                let clamped = AnnotationRenderer.clampedTranslation(
                    for: original.translationBounds,
                    rawDelta: rawDelta,
                    in: imgBounds
                )
                liveAnnotation = original.translated(by: clamped)
            }

        case .none:
            return
        }
        updateCursor(at: p)
        needsDisplay = true
    }

    private func handleLockedAnnotationMouseUp(from start: CGPoint, to p: CGPoint) {
        guard !lockedSelection.isEmpty else { return }
        if annotationDragMode != .none {
            handleAnnotationManipulationMouseUp(at: p)
            return
        }
        guard let tool = currentTool else { return }
        let sp = selectionPixelPoint(for: start)
        let ep = selectionPixelPoint(for: p)

        var result: Annotation?
        switch tool {
        case .rect:
            let r = normalizedDragRect(from: sp, to: ep)
            if r.width >= 3 && r.height >= 3 {
                result = .rect(r, color: currentColor, lineWidth: currentLineWidth)
            }
        case .ellipse:
            let r = normalizedDragRect(from: sp, to: ep)
            if r.width >= 3 && r.height >= 3 {
                result = .ellipse(r, color: currentColor, lineWidth: currentLineWidth)
            }
        case .arrow:
            break
        case .pen:
            if livePenPoints.count >= 2 {
                result = .pen(points: livePenPoints, color: currentColor, lineWidth: currentLineWidth)
            }
            livePenPoints.removeAll()
        case .mosaic:
            let r = normalizedDragRect(from: sp, to: ep)
            if r.width >= 3 && r.height >= 3 {
                let blockSize = max(8, min(48, currentLineWidth * 4))
                result = .mosaic(rect: r, blockSize: blockSize)
            }
        case .text:
            break
        case .step:
            let diameter = currentStepDiameterPx
            let center = AnnotationRenderer.clampedStepCenter(
                ep,
                diameter: diameter,
                in: selectionImageBounds
            )
            result = .step(
                number: nextStepNumber,
                center: center,
                color: currentColor,
                diameter: diameter
            )
        }
        liveAnnotation = nil
        if let result {
            onAnnotationAdded?(result)
            if result.isEditable, annotations.last == result {
                selectedAnnotationIndex = annotations.count - 1
            }
        }
        updateStepGhost()
        needsDisplay = true
    }

    private func handleAnnotationManipulationMouseUp(at p: CGPoint) {
        let mode = annotationDragMode
        annotationDragMode = .none
        dragStart = nil

        switch mode {
        case .creatingArrow(let sp):
            let ep = selectionPixelPoint(for: p)
            liveAnnotation = nil
            if hypot(ep.x - sp.x, ep.y - sp.y) >= 4 {
                let newArrow = Annotation.arrow(from: sp, to: ep, color: currentColor, lineWidth: currentLineWidth)
                onAnnotationAdded?(newArrow)
                if annotations.last == newArrow {
                    selectedAnnotationIndex = annotations.count - 1
                }
            }

        case .draggingArrowHandle(let idx, _, let origFrom, let origTo, _, _):
            let finalAnn = liveAnnotation
            editingAnnotationIndex = nil
            liveAnnotation = nil
            editBaseImage = nil
            editBaseIndex = nil
            editHasMosaicAbove = false
            if case let .arrow(newFrom, newTo, _, _)? = finalAnn,
               hypot(newTo.x - newFrom.x, newTo.y - newFrom.y) >= 4,
               (newFrom != origFrom || newTo != origTo) {
                onAnnotationUpdated?(idx, finalAnn!)
            }
            if annotations.indices.contains(idx), annotations[idx].isEditable {
                selectedAnnotationIndex = idx
            }

        case .resizingShape(let idx, _, _, _, let original):
            let finalAnn = liveAnnotation
            editingAnnotationIndex = nil
            liveAnnotation = nil
            editBaseImage = nil
            editBaseIndex = nil
            editHasMosaicAbove = false
            if let finalAnn, finalAnn != original {
                onAnnotationUpdated?(idx, finalAnn)
            }
            if annotations.indices.contains(idx), annotations[idx].isEditable {
                selectedAnnotationIndex = idx
            }

        case .movingBody(let idx, _, let original, let wasAlreadySelected, let didMove):
            let finalAnn = liveAnnotation
            editingAnnotationIndex = nil
            liveAnnotation = nil
            editBaseImage = nil
            editBaseIndex = nil
            editHasMosaicAbove = false
            if didMove, let finalAnn, finalAnn != original {
                onAnnotationUpdated?(idx, finalAnn)
                if annotations.indices.contains(idx), annotations[idx].isEditable {
                    selectedAnnotationIndex = idx
                }
            } else {
                if annotations.indices.contains(idx), annotations[idx].isEditable {
                    selectedAnnotationIndex = idx
                }
                if !didMove, wasAlreadySelected, currentTool == .text, case .text = original {
                    beginEditingExistingText(at: idx)
                    return
                }
            }

        case .none:
            break
        }
        updateCursor(at: p)
        updateStepGhost()
        needsDisplay = true
    }

    // MARK: - Inline text input

    public var isTextEditing: Bool { textField != nil }

    public func beginTextInput(at pointInView: CGPoint) {
        guard !lockedSelection.isEmpty else { return }
        if textField != nil {
            commitInlineTextIfNeeded()
        }
        let sel = lockedSelection
        let cp = CGPoint(x: min(max(pointInView.x, sel.minX), sel.maxX),
                         y: min(max(pointInView.y, sel.minY), sel.maxY))

        let tfHeight: CGFloat = 28
        let maxW = max(100, min(240, bounds.width - 12))
        let tfX = max(4, min(cp.x, bounds.width - maxW - 4))
        let tfY = max(4, min(cp.y, bounds.height - tfHeight - 4))

        // Account for NSTextField cell inset (~4pt x, ~3pt y) so committed CoreText matches preview position.
        editingTextIndex = nil
        editingTextColor = currentColor
        editingTextFontSize = nil
        textOrigin = selectionPixelPoint(for: CGPoint(x: tfX + 4, y: tfY + 3), clamped: false)

        presentTextField(
            frame: NSRect(x: tfX, y: tfY, width: maxW, height: tfHeight),
            initialText: "",
            color: currentColor,
            fontSizePoints: 18
        )
    }

    public func beginEditingExistingText(at index: Int) {
        guard !lockedSelection.isEmpty,
              annotations.indices.contains(index),
              case .text = annotations[index] else {
            return
        }
        if textField != nil {
            commitInlineTextIfNeeded()
        }
        guard annotations.indices.contains(index),
              case let .text(freshString, freshOrigin, freshColor, freshFontSize) = annotations[index] else {
            return
        }

        editingTextIndex = index
        editingTextColor = freshColor
        editingTextFontSize = freshFontSize
        textOrigin = freshOrigin
        selectedAnnotationIndex = index
        textEditBaseImage = nil
        textEditBaseIndex = nil

        let viewFontSize = max(12, freshFontSize / max(0.001, selectionScaleY))
        let font = NSFont.systemFont(ofSize: viewFontSize, weight: .semibold)
        let measuredW = ceil((freshString as NSString).size(withAttributes: [.font: font]).width)
        let tfHeight = max(28, ceil(viewFontSize * 1.55))
        let tfWidth = max(140, min(bounds.width - 12, max(240, measuredW + 40)))
        let viewOrigin = viewPoint(forSelectionPixel: freshOrigin)
        let tfX = max(4, min(viewOrigin.x - 4, bounds.width - tfWidth - 4))
        let tfY = max(4, min(viewOrigin.y - 3, bounds.height - tfHeight - 4))

        presentTextField(
            frame: NSRect(x: tfX, y: tfY, width: tfWidth, height: tfHeight),
            initialText: freshString,
            color: freshColor,
            fontSizePoints: viewFontSize
        )
    }

    private func presentTextField(frame: NSRect, initialText: String, color: RGBA, fontSizePoints: CGFloat) {
        let tf = NSTextField(frame: frame)
        tf.isBordered = false
        tf.isBezeled = false
        tf.drawsBackground = false
        tf.backgroundColor = .clear
        tf.font = NSFont.systemFont(ofSize: fontSizePoints, weight: .semibold)
        tf.textColor = color.nsColor
        tf.stringValue = initialText
        tf.placeholderString = nil
        tf.focusRingType = .none
        tf.target = self
        tf.action = #selector(commitText(_:))
        tf.delegate = self
        applyTextFieldChrome(tf, color: color)
        addSubview(tf)
        textField = tf
        window?.makeKey()
        window?.makeFirstResponder(tf)
        applyTextFieldChrome(tf, color: color)
        updateStepGhost()
        needsDisplay = true
    }

    /// Transparent inline editor whose caret uses the selected annotation color at 80% opacity.
    private func applyTextFieldChrome(_ tf: NSTextField, color: RGBA) {
        tf.wantsLayer = true
        tf.layer?.backgroundColor = NSColor.clear.cgColor
        tf.layer?.borderWidth = 0
        tf.layer?.borderColor = nil
        if let editor = (tf.currentEditor() ?? window?.fieldEditor(true, for: tf)) as? NSTextView {
            editor.drawsBackground = false
            editor.backgroundColor = .clear
            editor.insertionPointColor = color.nsColor.withAlphaComponent(0.8)
        }
    }

    private func resizeTextFieldToFitContent(_ tf: NSTextField) {
        let font = tf.font ?? NSFont.systemFont(ofSize: 18, weight: .semibold)
        let sample = tf.stringValue
        let measured = ceil((sample as NSString).size(withAttributes: [.font: font]).width)
        let maxAvailable = max(100, bounds.width - tf.frame.minX - 4)
        let targetW = max(min(240, maxAvailable), min(maxAvailable, measured + 36))
        if abs(tf.frame.width - targetW) > 1 {
            tf.frame.size.width = targetW
        }
    }

    @objc private func commitText(_ sender: NSTextField) {
        guard sender === textField else { return }
        let s = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let origin = textOrigin ?? .zero
        let editIdx = editingTextIndex
        let fontSize = editingTextFontSize ?? (18 * selectionScaleY)
        let color = editingTextColor ?? currentColor
        let enterCommit: Bool = {
            guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
            return event.keyCode == 36 || event.keyCode == 76
        }()
        let shouldReopen = (reopenTextInputAfterCommit || enterCommit) && editIdx == nil && !s.isEmpty && currentTool == .text
        reopenTextInputAfterCommit = false
        cancelTextInput()
        if let editIdx {
            if s.isEmpty {
                clearAnnotationSelectionState()
                onAnnotationRemoved?(editIdx)
            } else {
                let updated = Annotation.text(string: s, origin: origin, color: color, fontSize: fontSize)
                onAnnotationUpdated?(editIdx, updated)
                if annotations.indices.contains(editIdx), case .text = annotations[editIdx] {
                    selectedAnnotationIndex = editIdx
                }
            }
        } else if !s.isEmpty {
            let added = Annotation.text(string: s, origin: origin, color: color, fontSize: fontSize)
            onAnnotationAdded?(added)
            if annotations.last == added {
                selectedAnnotationIndex = annotations.count - 1
            }
            if shouldReopen {
                beginNextTextInput(afterOrigin: origin, fontSize: fontSize)
            }
        }
    }

    private func beginNextTextInput(afterOrigin origin: CGPoint, fontSize: CGFloat) {
        let viewOrigin = viewPoint(forSelectionPixel: origin)
        let line = max(22, fontSize / max(0.001, selectionScaleY) + 6)
        clearAnnotationSelectionState()
        beginTextInput(at: CGPoint(x: viewOrigin.x, y: viewOrigin.y + line))
    }

    /// Commit any active inline text field before exporting or switching focus.
    public func commitInlineTextIfNeeded() {
        guard let tf = textField else { return }
        commitText(tf)
    }

    public func cancelTextInput() {
        textField?.delegate = nil
        textField?.target = nil
        textField?.action = nil
        textField?.removeFromSuperview()
        textField = nil
        textOrigin = nil
        editingTextIndex = nil
        editingTextColor = nil
        editingTextFontSize = nil
        textEditBaseImage = nil
        textEditBaseIndex = nil
        reopenTextInputAfterCommit = false
        window?.makeFirstResponder(self)
        updateStepGhost()
        needsDisplay = true
    }

    // MARK: - Keyboard fallback

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            if isTextEditing { cancelTextInput() } else { onCancel?() }
            return
        }
        if (event.keyCode == 51 || event.keyCode == 117) && deleteSelectedAnnotationIfNeeded() {
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76) && isLocked { // Return / Enter
            onCopy?()
            return
        }
        super.keyDown(with: event)
    }
}

extension OverlayView: NSTextFieldDelegate {
    public func controlTextDidChange(_ obj: Notification) {
        guard let tf = textField else { return }
        resizeTextFieldToFitContent(tf)
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelTextInput()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            reopenTextInputAfterCommit = true
        }
        return false
    }
}

// MARK: - Passive Layered Subviews (GPU Backdrop + Dynamic Overlay Canvas + Lightweight Step Ghost)

/// Displays the static frozen display snapshot in its own layer-backed view.
/// Because `OverlayView` only forwards invalidations to `OverlayCanvasView`, this view draws
/// `display.image` once on presentation and never redraws during hover/drag/annotation.
private final class OverlayBackdropView: NSView {
    private let image: CGImage
    private(set) var drawCount = 0

    init(frame: NSRect, image: CGImage) {
        self.image = image
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        drawCount += 1
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.interpolationQuality = .high
        ctx.draw(image, in: bounds)
        ctx.restoreGState()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Transparent dynamic overlay canvas drawn on top of `OverlayBackdropView`.
private final class OverlayCanvasView: NSView {
    weak var owner: OverlayView?
    private(set) var drawCount = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        drawCount += 1
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        owner?.drawOverlayContent(in: ctx, dirtyRect: dirtyRect)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Tiny floating view rendering the translucent step-badge hover preview.
/// Moving the cursor only updates its `frame.origin` (GPU layer reposition), avoiding full-screen redraws.
private final class StepGhostView: NSView {
    private var number: Int = 1
    private var color: RGBA = .red
    private var diameterView: CGFloat = 24

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    func configure(number: Int, color: RGBA, diameterView: CGFloat) {
        let changed = self.number != number
            || self.color != color
            || abs(self.diameterView - diameterView) > 0.25
        guard changed else { return }
        self.number = number
        self.color = color
        self.diameterView = diameterView
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let ghost = Annotation.step(
            number: number,
            center: CGPoint(x: bounds.midX, y: bounds.midY),
            color: color,
            diameter: diameterView
        )
        ctx.saveGState()
        ctx.setAlpha(0.55)
        AnnotationRenderer.draw([ghost], in: ctx)
        ctx.restoreGState()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
