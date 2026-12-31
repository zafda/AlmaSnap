import AppKit

public enum AnnotationTool: Int, CaseIterable {
    case rect, ellipse, arrow, pen, mosaic, text, step

    public var symbolName: String {
        switch self {
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil.tip"
        case .mosaic: return "square.grid.3x3"
        case .text: return "textformat"
        case .step: return "1.circle"
        }
    }
    public var tooltip: String {
        switch self {
        case .rect: return "矩形 (R)"
        case .ellipse: return "椭圆 (O)"
        case .arrow: return "箭头 (A)"
        case .pen: return "画笔 (P)"
        case .mosaic: return "马赛克 (M)"
        case .text: return "文字 (T)"
        case .step: return "序号 (N)"
        }
    }

    public var isShapeGroupTool: Bool {
        switch self {
        case .rect, .ellipse, .pen: return true
        case .arrow, .mosaic, .text, .step: return false
        }
    }

    public static let shapeGroupTools: [AnnotationTool] = [.rect, .ellipse, .pen]
    public static let standaloneTools: [AnnotationTool] = [.arrow, .mosaic, .text, .step]
}

/// Horizontal floating toolbar shown near the locked selection.
public final class ToolbarView: NSView {
    public static let height: CGFloat = 44
    public static let lastShapeToolDefaultsKey = "AlmaSnap.lastShapeTool"

    public static func loadLastShapeTool(defaults: UserDefaults = .standard) -> AnnotationTool {
        guard let raw = defaults.object(forKey: lastShapeToolDefaultsKey) as? Int,
              let tool = AnnotationTool(rawValue: raw),
              tool.isShapeGroupTool else {
            return .rect
        }
        return tool
    }

    public static func saveLastShapeTool(_ tool: AnnotationTool, defaults: UserDefaults = .standard) {
        guard tool.isShapeGroupTool else { return }
        defaults.set(tool.rawValue, forKey: lastShapeToolDefaultsKey)
    }

    public var onSelectTool: ((AnnotationTool?) -> Void)?
    public var onSelectColor: ((RGBA) -> Void)?
    public var onSelectLineWidth: ((Int) -> Void)?
    public var onUndo: (() -> Void)?
    public var onRedo: (() -> Void)?
    public var onCopy: (() -> Void)?
    public var onSave: (() -> Void)?
    public var onPin: (() -> Void)?
    public var onOCR: (() -> Void)?
    public var onCancel: (() -> Void)?

    private var selectedTool: AnnotationTool?
    private var lastShapeTool: AnnotationTool = ToolbarView.loadLastShapeTool()
    private var toolButtons: [AnnotationTool: NSButton] = [:]
    private var shapeGroupButton: NSButton!
    private var colorButton: NSButton!
    private var currentColor: RGBA = .red
    private var currentLineWidthIndex: Int = OverlayController.defaultLineWidthIndex
    private var stylePopover: NSPopover?
    private var shapePopover: NSPopover?
    private var undoButton: NSButton!
    private var redoButton: NSButton!
    private var trackingArea: NSTrackingArea?

    public override var isFlipped: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public init(width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.92).cgColor
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.15).cgColor
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview == nil {
            closePopovers()
        }
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .cursorUpdate, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    public override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    public override func mouseMoved(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    // Swallow all mouse events landing on toolbar background, separators, gaps, or disabled buttons
    // so they NEVER propagate to OverlayView and trigger outside-selection copy/cancel.
    public override func mouseDown(with event: NSEvent) {}
    public override func mouseDragged(with event: NSEvent) {}
    public override func mouseUp(with event: NSEvent) {}
    public override func rightMouseDown(with event: NSEvent) {}

    private func makeButton(_ symbol: String, tooltip: String, action: Selector) -> NSButton {
        let b = NSButton(frame: NSRect(x: 0, y: 0, width: 32, height: 32))
        b.isBordered = false
        b.imagePosition = .imageOnly
        applySymbol(symbol, to: b, tooltip: tooltip)
        b.contentTintColor = .white
        b.target = self
        b.action = action
        b.wantsLayer = true
        b.layer?.cornerRadius = 6
        return b
    }

    private func applySymbol(_ symbol: String, to button: NSButton, tooltip: String) {
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            button.image = img.withSymbolConfiguration(cfg)
        }
        button.toolTip = tooltip
    }

    private func build() {
        var x: CGFloat = 8
        let step: CGFloat = 34
        let y: CGFloat = 6

        shapeGroupButton = makeButton(lastShapeTool.symbolName, tooltip: "形状 (R / O / P)", action: #selector(shapeGroupClicked))
        shapeGroupButton.frame.origin = CGPoint(x: x, y: y)
        addSubview(shapeGroupButton)
        x += step

        for tool in AnnotationTool.standaloneTools {
            let b = makeButton(tool.symbolName, tooltip: tool.tooltip, action: #selector(toolClicked(_:)))
            b.tag = tool.rawValue
            b.frame.origin = CGPoint(x: x, y: y)
            addSubview(b)
            toolButtons[tool] = b
            x += step
        }
        x += 4
        x = addSeparator(at: x, y: y)

        colorButton = NSButton(frame: NSRect(x: x, y: y, width: 32, height: 32))
        colorButton.isBordered = false
        colorButton.title = ""
        colorButton.wantsLayer = true
        colorButton.target = self
        colorButton.action = #selector(styleButtonClicked)
        colorButton.toolTip = "颜色与线宽"
        addSubview(colorButton)
        x += step

        x = addSeparator(at: x, y: y)
        undoButton = makeButton("arrow.uturn.backward", tooltip: "撤销 ⌘Z", action: #selector(undoClicked))
        undoButton.frame.origin = CGPoint(x: x, y: y); addSubview(undoButton); x += step
        redoButton = makeButton("arrow.uturn.forward", tooltip: "重做 ⇧⌘Z", action: #selector(redoClicked))
        redoButton.frame.origin = CGPoint(x: x, y: y); addSubview(redoButton); x += step

        x = addSeparator(at: x, y: y)
        let saveB = makeButton("arrow.down.to.line", tooltip: "保存 ⌘S", action: #selector(saveClicked))
        saveB.frame.origin = CGPoint(x: x, y: y); addSubview(saveB); x += step
        let pinB = makeButton("pin", tooltip: "贴图 D / ⌘D", action: #selector(pinClicked))
        pinB.frame.origin = CGPoint(x: x, y: y); addSubview(pinB); x += step
        let ocrB = makeButton("text.viewfinder", tooltip: "提取文字 I", action: #selector(ocrClicked))
        ocrB.frame.origin = CGPoint(x: x, y: y); addSubview(ocrB); x += step
        let cancelB = makeButton("xmark", tooltip: "取消 Esc", action: #selector(cancelClicked))
        cancelB.frame.origin = CGPoint(x: x, y: y); addSubview(cancelB); x += step

        x = addSeparator(at: x, y: y)
        let confirmB = makeButton("checkmark", tooltip: "完成并复制 Enter", action: #selector(confirmClicked))
        confirmB.contentTintColor = .white
        confirmB.frame.origin = CGPoint(x: x, y: y); addSubview(confirmB); x += step + 4

        self.setFrameSize(NSSize(width: x, height: Self.height))
        setSelectedTool(nil)
        setColor(.red)
        setLineWidthIndex(OverlayController.defaultLineWidthIndex)
        setUndoRedo(canUndo: false, canRedo: false)
    }

    private func addSeparator(at x: CGFloat, y: CGFloat) -> CGFloat {
        let v = NSView(frame: NSRect(x: x + 2, y: y + 4, width: 1, height: 24))
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.18).cgColor
        addSubview(v)
        return x + 8
    }

    public func setSelectedTool(_ tool: AnnotationTool?) {
        selectedTool = tool
        if let tool, tool.isShapeGroupTool {
            lastShapeTool = tool
            Self.saveLastShapeTool(tool)
        }
        applySymbol(lastShapeTool.symbolName, to: shapeGroupButton, tooltip: "形状 (R / O / P)")
        let shapeSelected = selectedTool?.isShapeGroupTool == true
        shapeGroupButton.layer?.backgroundColor = (shapeSelected ? NSColor(calibratedWhite: 1, alpha: 0.25) : NSColor.clear).cgColor
        for (t, b) in toolButtons {
            b.layer?.backgroundColor = (t == tool ? NSColor(calibratedWhite: 1, alpha: 0.25) : NSColor.clear).cgColor
        }
    }

    public func setColor(_ color: RGBA) {
        currentColor = color
        guard let colorButton else { return }
        let inset: CGFloat = 7
        let circle = CALayer()
        circle.frame = CGRect(x: inset, y: inset, width: 18, height: 18)
        circle.backgroundColor = color.nsColor.cgColor
        circle.cornerRadius = 9
        circle.borderWidth = 1.5
        circle.borderColor = NSColor.white.cgColor
        colorButton.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        colorButton.layer?.addSublayer(circle)
        colorButton.toolTip = "颜色 \(color.hexString) · 线宽"
    }

    public func setLineWidthIndex(_ index: Int) {
        currentLineWidthIndex = max(0, min(index, 2))
        let names = ["小", "中", "大"]
        colorButton?.toolTip = "颜色 \(currentColor.hexString) · 线宽：\(names[currentLineWidthIndex])"
    }

    public func setUndoRedo(canUndo: Bool, canRedo: Bool) {
        undoButton?.isEnabled = canUndo
        redoButton?.isEnabled = canRedo
        undoButton?.alphaValue = canUndo ? 1 : 0.35
        redoButton?.alphaValue = canRedo ? 1 : 0.35
    }

    @objc private func shapeGroupClicked() {
        if shapePopover?.isShown == true {
            shapePopover?.close()
            return
        }
        closePopovers()
        if selectedTool?.isShapeGroupTool != true {
            setSelectedTool(lastShapeTool)
            onSelectTool?(lastShapeTool)
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = makeShapePickerController()
        popover.show(relativeTo: shapeGroupButton.bounds, of: shapeGroupButton, preferredEdge: .maxY)
        shapePopover = popover
    }

    @objc private func toolClicked(_ sender: NSButton) {
        guard let t = AnnotationTool(rawValue: sender.tag) else { return }
        let next: AnnotationTool? = (selectedTool == t) ? nil : t
        setSelectedTool(next)
        onSelectTool?(next)
    }

    @objc private func styleButtonClicked() {
        if stylePopover?.isShown == true {
            stylePopover?.close()
            return
        }
        closePopovers()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = makeStylePickerController()
        popover.show(relativeTo: colorButton.bounds, of: colorButton, preferredEdge: .maxY)
        stylePopover = popover
    }

    private func makeShapePickerController() -> NSViewController {
        let controller = NSViewController()
        let tools = AnnotationTool.shapeGroupTools
        let width = CGFloat(tools.count) * 36 + 16
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 44))
        for (i, tool) in tools.enumerated() {
            let button = makeButton(tool.symbolName, tooltip: tool.tooltip, action: #selector(shapeToolClicked(_:)))
            button.tag = tool.rawValue
            button.frame.origin = CGPoint(x: 8 + CGFloat(i) * 36, y: 6)
            button.contentTintColor = .labelColor
            let selected = (selectedTool ?? lastShapeTool) == tool
            button.layer?.backgroundColor = (selected ? NSColor(calibratedWhite: 0, alpha: 0.12) : NSColor.clear).cgColor
            view.addSubview(button)
        }
        controller.view = view
        return controller
    }

    private func makeStylePickerController() -> NSViewController {
        let controller = NSViewController()
        let colorCount = RGBA.palette.count
        let colorBlockWidth = CGFloat(colorCount) * 28
        let dividerX = 8 + colorBlockWidth + 6
        let widthStartX = dividerX + 12
        let width = widthStartX + 3 * 32 + 8
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 40))

        for (i, color) in RGBA.palette.enumerated() {
            let button = NSButton(frame: NSRect(x: 8 + CGFloat(i) * 28, y: 11, width: 18, height: 18))
            button.isBordered = false
            button.title = ""
            button.wantsLayer = true
            button.layer?.backgroundColor = color.nsColor.cgColor
            button.layer?.cornerRadius = 9
            button.layer?.borderWidth = (color == currentColor) ? 2.5 : 1
            button.layer?.borderColor = NSColor.white.cgColor
            button.tag = i
            button.target = self
            button.action = #selector(colorClicked(_:))
            button.toolTip = "颜色 \(color.hexString)"
            view.addSubview(button)
        }

        let divider = NSTextField(labelWithString: "|")
        divider.frame = NSRect(x: dividerX, y: 10, width: 10, height: 20)
        divider.alignment = .center
        divider.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        divider.textColor = NSColor.secondaryLabelColor
        view.addSubview(divider)

        let sizes: [CGFloat] = [7, 11, 15]
        let names = ["小", "中", "大"]
        for i in 0..<3 {
            let button = NSButton(frame: NSRect(x: widthStartX + CGFloat(i) * 32, y: 4, width: 28, height: 32))
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            if let img = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "线宽：\(names[i])") {
                let cfg = NSImage.SymbolConfiguration(pointSize: sizes[i], weight: .medium)
                button.image = img.withSymbolConfiguration(cfg)
            }
            button.contentTintColor = .labelColor
            button.tag = i
            button.target = self
            button.action = #selector(lineWidthClicked(_:))
            button.toolTip = "线宽：\(names[i])"
            if i == currentLineWidthIndex {
                button.layer?.backgroundColor = NSColor(calibratedWhite: 0, alpha: 0.12).cgColor
            }
            view.addSubview(button)
        }

        controller.view = view
        return controller
    }

    @objc private func shapeToolClicked(_ sender: NSButton) {
        guard let tool = AnnotationTool(rawValue: sender.tag), tool.isShapeGroupTool else { return }
        let next: AnnotationTool? = (selectedTool == tool) ? nil : tool
        setSelectedTool(next)
        onSelectTool?(next)
        shapePopover?.close()
    }

    @objc private func colorClicked(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < RGBA.palette.count else { return }
        let c = RGBA.palette[sender.tag]
        setColor(c)
        onSelectColor?(c)
        refreshStylePopoverIfNeeded()
    }

    @objc private func lineWidthClicked(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag <= 2 else { return }
        setLineWidthIndex(sender.tag)
        onSelectLineWidth?(sender.tag)
        refreshStylePopoverIfNeeded()
    }

    private func refreshStylePopoverIfNeeded() {
        guard stylePopover?.isShown == true else { return }
        stylePopover?.contentViewController = makeStylePickerController()
    }

    private func closePopovers() {
        shapePopover?.close()
        stylePopover?.close()
        shapePopover = nil
        stylePopover = nil
    }

    @objc private func undoClicked() { onUndo?() }
    @objc private func redoClicked() { onRedo?() }
    @objc private func saveClicked() { onSave?() }
    @objc private func pinClicked() { onPin?() }
    @objc private func ocrClicked() { onOCR?() }
    @objc private func cancelClicked() { onCancel?() }
    @objc private func confirmClicked() { onCopy?() }

    /// Total width of the toolbar as laid out (keep in sync with `build()`).
    public static func estimatedWidth() -> CGFloat {
        var w: CGFloat = 8
        w += 34
        w += CGFloat(AnnotationTool.standaloneTools.count) * 34
        w += 4 + 8
        w += 34
        w += 8
        w += 2 * 34
        w += 8
        w += 4 * 34
        w += 8
        w += 34 + 4
        return w
    }
}
