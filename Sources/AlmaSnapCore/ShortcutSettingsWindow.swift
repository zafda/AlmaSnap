import AppKit
import Carbon.HIToolbox

/// Native macOS control and settings panel for quick capture actions,
/// configuring double-tap modifier triggers, and custom keyboard shortcuts.
public final class ShortcutSettingsWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let readyBanner = NSBox()
    private let readyBannerLabel = NSTextField(wrappingLabelWithString: "")
    private let moveBanner = NSBox()
    private let doubleTapPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let permissionLabel = NSTextField(labelWithString: "")
    private let permissionButton = NSButton(title: "去授权辅助功能…", target: nil, action: nil)

    private let regionRecorder = ShortcutRecorderButton()
    private let fullScreenRecorder = ShortcutRecorderButton()
    private let pinClipboardRecorder = ShortcutRecorderButton()
    private let copyColorRecorder = ShortcutRecorderButton()
    private let statusLabel = NSTextField(labelWithString: "")

    private var settings: TriggerSettings
    public var onSettingsChanged: ((TriggerSettings) -> Void)?
    public var onRecordingStateChanged: ((Bool) -> Void)?
    public var onRequestAccessibility: (() -> Void)?
    public var onMoveToApplications: (() -> Void)?
    public var onStartRegion: (() -> Void)?
    public var onStartFullScreen: (() -> Void)?
    public var onQuit: (() -> Void)?
    public var onClosed: (() -> Void)?

    internal var isVisible: Bool { window.isVisible }
    internal var isReadyBannerVisibleForTesting: Bool { !readyBanner.isHidden }
    internal var isMoveBannerVisibleForTesting: Bool { !moveBanner.isHidden }
    internal var windowForTesting: NSWindow { window }

    public init(settings: TriggerSettings) {
        self.settings = settings
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 468, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = "AlmaSnap"
        w.isReleasedWhenClosed = false
        w.center()
        self.window = w
        super.init()
        w.delegate = self
        buildUI()
        applySettingsToUI()
    }

    deinit {
        regionRecorder.cancelRecording()
        fullScreenRecorder.cancelRecording()
        pinClipboardRecorder.cancelRecording()
        copyColorRecorder.cancelRecording()
        window.delegate = nil
    }

    public func show(
        settings: TriggerSettings,
        regionRegistered: Bool,
        fullScreenRegistered: Bool,
        pinClipboardRegistered: Bool = true,
        showReadyBanner: Bool = false,
        showMoveToApplicationsBanner: Bool = ApplicationsRelocation.shouldOfferMoveBanner(for: Bundle.main.bundleURL)
    ) {
        self.settings = settings
        readyBanner.isHidden = !showReadyBanner
        moveBanner.isHidden = !showMoveToApplicationsBanner
        applySettingsToUI()
        updateRegistrationStatus(
            regionRegistered: regionRegistered,
            fullScreenRegistered: fullScreenRegistered,
            pinClipboardRegistered: pinClipboardRegistered
        )
        refreshPermissionUI()
        if let contentView = window.contentView {
            contentView.layoutSubtreeIfNeeded()
            let fit = contentView.fittingSize
            window.setContentSize(NSSize(width: max(468, fit.width), height: fit.height))
        }
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    public func refreshPermissionUI() {
        let needsAX = settings.doubleTapKey != .off
        if !needsAX {
            permissionLabel.stringValue = "双击触发已关闭；传统组合键无需辅助功能权限。"
            permissionLabel.textColor = .secondaryLabelColor
            permissionButton.isHidden = true
            return
        }

        if DoubleTapMonitor.hasAccessibilityPermission() {
            permissionLabel.stringValue = "✓ 辅助功能权限已开启，双击触发在所有 App 中生效。"
            permissionLabel.textColor = .systemGreen
            permissionButton.isHidden = true
        } else {
            permissionLabel.stringValue = "⚠️ 双击触发需要「辅助功能」权限才能在其他 App 中生效。"
            permissionLabel.textColor = .systemOrange
            permissionButton.isHidden = false
        }
    }

    public func updateRegistrationStatus(
        regionRegistered: Bool,
        fullScreenRegistered: Bool,
        pinClipboardRegistered: Bool = true
    ) {
        var warnings: [String] = []
        if settings.regionHotKey != nil && !regionRegistered {
            warnings.append("区域截图组合键可能已被其他应用占用")
        }
        if settings.fullScreenHotKey != nil && !fullScreenRegistered {
            warnings.append("全屏截图组合键可能已被其他应用占用")
        }
        if settings.pinClipboardHotKey != nil && !pinClipboardRegistered {
            warnings.append("剪贴板贴图组合键可能已被其他应用占用")
        }
        if warnings.isEmpty {
            statusLabel.stringValue = "提示：支持通过 almasnap://capture、fullscreen、pin 外部触发。"
            statusLabel.textColor = .secondaryLabelColor
        } else {
            statusLabel.stringValue = "⚠️ " + warnings.joined(separator: "；")
            statusLabel.textColor = .systemOrange
        }
    }

    public func windowWillClose(_ notification: Notification) {
        regionRecorder.cancelRecording()
        fullScreenRecorder.cancelRecording()
        pinClipboardRecorder.cancelRecording()
        copyColorRecorder.cancelRecording()
        onClosed?()
    }

    private func buildUI() {
        guard let contentView = window.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16)
        ])

        // Ready banner (shown once right after relaunching from permission onboarding)
        readyBanner.boxType = .custom
        readyBanner.isTransparent = false
        readyBanner.cornerRadius = 8
        readyBanner.borderWidth = 0.75
        readyBanner.borderColor = NSColor.systemGreen.withAlphaComponent(0.35)
        readyBanner.fillColor = NSColor.systemGreen.withAlphaComponent(0.10)
        readyBanner.contentViewMargins = NSSize(width: 12, height: 8)
        readyBanner.isHidden = true

        readyBannerLabel.stringValue = "✓ 权限已就绪，现在可以开始截图。若菜单栏图标被刘海遮挡，随时双击 AlmaSnap 即可打开此面板。"
        readyBannerLabel.font = .systemFont(ofSize: 12)
        readyBannerLabel.textColor = .labelColor
        readyBannerLabel.preferredMaxLayoutWidth = 404
        readyBannerLabel.translatesAutoresizingMaskIntoConstraints = false
        if let bannerContent = readyBanner.contentView {
            bannerContent.addSubview(readyBannerLabel)
            NSLayoutConstraint.activate([
                readyBannerLabel.topAnchor.constraint(equalTo: bannerContent.topAnchor),
                readyBannerLabel.leadingAnchor.constraint(equalTo: bannerContent.leadingAnchor),
                readyBannerLabel.trailingAnchor.constraint(equalTo: bannerContent.trailingAnchor),
                readyBannerLabel.bottomAnchor.constraint(equalTo: bannerContent.bottomAnchor)
            ])
        }
        root.addArrangedSubview(readyBanner)
        readyBanner.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Move-to-Applications banner (shown whenever running a .app outside /Applications)
        moveBanner.boxType = .custom
        moveBanner.isTransparent = false
        moveBanner.cornerRadius = 8
        moveBanner.borderWidth = 0.75
        moveBanner.borderColor = NSColor.systemOrange.withAlphaComponent(0.40)
        moveBanner.fillColor = NSColor.systemOrange.withAlphaComponent(0.10)
        moveBanner.contentViewMargins = NSSize(width: 12, height: 8)
        moveBanner.isHidden = true

        let moveLabel = NSTextField(wrappingLabelWithString: "当前未在「应用程序」文件夹运行，建议移入以稳定保存权限与开机自启。")
        moveLabel.font = .systemFont(ofSize: 12)
        moveLabel.textColor = .labelColor
        moveLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let moveBtn = NSButton(title: "移入并重启", target: self, action: #selector(moveToApplications))
        moveBtn.bezelStyle = .rounded
        moveBtn.controlSize = .small
        moveBtn.setContentHuggingPriority(.required, for: .horizontal)
        moveBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

        let moveRow = NSStackView(views: [moveLabel, moveBtn])
        moveRow.orientation = .horizontal
        moveRow.alignment = .centerY
        moveRow.spacing = 10
        moveRow.translatesAutoresizingMaskIntoConstraints = false
        if let moveContent = moveBanner.contentView {
            moveContent.addSubview(moveRow)
            NSLayoutConstraint.activate([
                moveRow.topAnchor.constraint(equalTo: moveContent.topAnchor),
                moveRow.leadingAnchor.constraint(equalTo: moveContent.leadingAnchor),
                moveRow.trailingAnchor.constraint(equalTo: moveContent.trailingAnchor),
                moveRow.bottomAnchor.constraint(equalTo: moveContent.bottomAnchor)
            ])
        }
        root.addArrangedSubview(moveBanner)
        moveBanner.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Quick Actions row (useful when menu bar icon is hidden behind a notch)
        let regionActionBtn = makeActionButton(title: "区域截图", symbol: "viewfinder", action: #selector(triggerRegionCapture))
        let fullActionBtn = makeActionButton(title: "全屏截图", symbol: "rectangle.dashed", action: #selector(triggerFullScreenCapture))
        let permActionBtn = makeActionButton(title: "权限引导…", symbol: "lock.shield", action: #selector(requestAccessibility))
        let quitActionBtn = makeActionButton(title: "退出", symbol: nil, action: #selector(quitApp))

        let quickSpacer = NSView()
        quickSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let quickBar = NSStackView(views: [regionActionBtn, fullActionBtn, permActionBtn, quickSpacer, quitActionBtn])
        quickBar.orientation = .horizontal
        quickBar.alignment = .centerY
        quickBar.spacing = 8
        root.addArrangedSubview(quickBar)
        quickBar.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let sep0 = NSBox()
        sep0.boxType = .separator
        root.addArrangedSubview(sep0)
        sep0.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Row 1: Double-tap modifier
        for option in DoubleTapKey.allCases {
            doubleTapPopup.addItem(withTitle: option.displayName)
            doubleTapPopup.lastItem?.representedObject = option.rawValue
        }
        doubleTapPopup.target = self
        doubleTapPopup.action = #selector(doubleTapChanged)

        let doubleTapRow = makeRow(title: "双击触发截图：", control: doubleTapPopup)
        root.addArrangedSubview(doubleTapRow)

        // Permission hint row
        permissionLabel.font = .systemFont(ofSize: 11.5)
        permissionLabel.lineBreakMode = .byWordWrapping
        permissionLabel.maximumNumberOfLines = 2

        permissionButton.bezelStyle = .rounded
        permissionButton.controlSize = .small
        permissionButton.font = .systemFont(ofSize: 11.5)
        permissionButton.target = self
        permissionButton.action = #selector(requestAccessibility)

        let permRow = NSStackView(views: [permissionLabel, permissionButton])
        permRow.orientation = .horizontal
        permRow.alignment = .centerY
        permRow.spacing = 8
        root.addArrangedSubview(permRow)

        // Divider
        let sep1 = NSBox()
        sep1.boxType = .separator
        root.addArrangedSubview(sep1)
        sep1.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Row 2: Region shortcut
        regionRecorder.onComboRecorded = { [weak self] combo in
            guard let self else { return }
            self.settings.regionHotKey = combo
            self.notifySettingsChanged()
        }
        regionRecorder.onRecordingStateChanged = { [weak self] recording in
            if recording {
                self?.fullScreenRecorder.cancelRecording()
                self?.pinClipboardRecorder.cancelRecording()
                self?.copyColorRecorder.cancelRecording()
            }
            self?.onRecordingStateChanged?(recording)
        }
        let regionClear = makeClearButton(action: #selector(clearRegionShortcut))
        let regionControls = NSStackView(views: [regionRecorder, regionClear])
        regionControls.orientation = .horizontal
        regionControls.spacing = 8
        root.addArrangedSubview(makeRow(title: "区域截图快捷键：", control: regionControls))

        // Row 3: Fullscreen shortcut
        fullScreenRecorder.onComboRecorded = { [weak self] combo in
            guard let self else { return }
            self.settings.fullScreenHotKey = combo
            self.notifySettingsChanged()
        }
        fullScreenRecorder.onRecordingStateChanged = { [weak self] recording in
            if recording {
                self?.regionRecorder.cancelRecording()
                self?.pinClipboardRecorder.cancelRecording()
                self?.copyColorRecorder.cancelRecording()
            }
            self?.onRecordingStateChanged?(recording)
        }
        let fullClear = makeClearButton(action: #selector(clearFullScreenShortcut))
        let fullControls = NSStackView(views: [fullScreenRecorder, fullClear])
        fullControls.orientation = .horizontal
        fullControls.spacing = 8
        root.addArrangedSubview(makeRow(title: "全屏截图快捷键：", control: fullControls))

        // Row 4: Pin clipboard image shortcut
        pinClipboardRecorder.onComboRecorded = { [weak self] combo in
            guard let self else { return }
            self.settings.pinClipboardHotKey = combo
            self.notifySettingsChanged()
        }
        pinClipboardRecorder.onRecordingStateChanged = { [weak self] recording in
            if recording {
                self?.regionRecorder.cancelRecording()
                self?.fullScreenRecorder.cancelRecording()
                self?.copyColorRecorder.cancelRecording()
            }
            self?.onRecordingStateChanged?(recording)
        }
        let pinClear = makeClearButton(action: #selector(clearPinClipboardShortcut))
        let pinControls = NSStackView(views: [pinClipboardRecorder, pinClear])
        pinControls.orientation = .horizontal
        pinControls.spacing = 8
        root.addArrangedSubview(makeRow(title: "剪贴板贴图快捷键：", control: pinControls))

        // Row 5: Overlay color-copy shortcut (bare keys allowed; not a global Carbon hotkey)
        copyColorRecorder.allowsUnmodifiedKeys = true
        copyColorRecorder.onComboRecorded = { [weak self] combo in
            guard let self else { return }
            self.settings.copyColorHotKey = combo
            self.notifySettingsChanged()
        }
        copyColorRecorder.onRecordingStateChanged = { [weak self] recording in
            if recording {
                self?.regionRecorder.cancelRecording()
                self?.fullScreenRecorder.cancelRecording()
                self?.pinClipboardRecorder.cancelRecording()
            }
            self?.onRecordingStateChanged?(recording)
        }
        let copyColorClear = makeClearButton(action: #selector(clearCopyColorShortcut))
        let copyColorControls = NSStackView(views: [copyColorRecorder, copyColorClear])
        copyColorControls.orientation = .horizontal
        copyColorControls.spacing = 8
        root.addArrangedSubview(makeRow(title: "取色快捷键：", control: copyColorControls))

        // Status / URL Scheme hint
        statusLabel.font = .systemFont(ofSize: 11.5)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 2
        root.addArrangedSubview(statusLabel)

        // Footer buttons
        let resetBtn = NSButton(title: "恢复默认", target: self, action: #selector(resetDefaults))
        resetBtn.bezelStyle = .rounded

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let closeBtn = NSButton(title: "完成", target: self, action: #selector(closeWindow))
        closeBtn.bezelStyle = .rounded
        closeBtn.keyEquivalent = "\r"

        let footer = NSStackView(views: [resetBtn, spacer, closeBtn])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    private func makeRow(title: String, control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.alignment = .right
        label.font = .systemFont(ofSize: 13)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 128).isActive = true

        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    private func makeClearButton(action: Selector) -> NSButton {
        let btn = NSButton(title: "清除", target: self, action: action)
        btn.bezelStyle = .rounded
        btn.controlSize = .regular
        return btn
    }

    private func makeActionButton(title: String, symbol: String?, action: Selector) -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        btn.bezelStyle = .rounded
        btn.controlSize = .regular
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            btn.image = img
            btn.imagePosition = .imageLeading
        }
        return btn
    }

    private func applySettingsToUI() {
        if let idx = DoubleTapKey.allCases.firstIndex(of: settings.doubleTapKey) {
            doubleTapPopup.selectItem(at: idx)
        }
        regionRecorder.combo = settings.regionHotKey
        fullScreenRecorder.combo = settings.fullScreenHotKey
        pinClipboardRecorder.combo = settings.pinClipboardHotKey
        copyColorRecorder.combo = settings.copyColorHotKey
        refreshPermissionUI()
    }

    private func notifySettingsChanged() {
        onSettingsChanged?(settings)
        refreshPermissionUI()
    }

    @objc private func doubleTapChanged() {
        guard let raw = doubleTapPopup.selectedItem?.representedObject as? String,
              let key = DoubleTapKey(rawValue: raw) else { return }
        settings.doubleTapKey = key
        notifySettingsChanged()
    }

    @objc private func clearRegionShortcut() {
        regionRecorder.cancelRecording()
        settings.regionHotKey = nil
        regionRecorder.combo = nil
        notifySettingsChanged()
    }

    @objc private func clearFullScreenShortcut() {
        fullScreenRecorder.cancelRecording()
        settings.fullScreenHotKey = nil
        fullScreenRecorder.combo = nil
        notifySettingsChanged()
    }

    @objc private func clearPinClipboardShortcut() {
        pinClipboardRecorder.cancelRecording()
        settings.pinClipboardHotKey = nil
        pinClipboardRecorder.combo = nil
        notifySettingsChanged()
    }

    @objc private func clearCopyColorShortcut() {
        copyColorRecorder.cancelRecording()
        settings.copyColorHotKey = nil
        copyColorRecorder.combo = nil
        notifySettingsChanged()
    }

    @objc private func resetDefaults() {
        regionRecorder.cancelRecording()
        fullScreenRecorder.cancelRecording()
        pinClipboardRecorder.cancelRecording()
        copyColorRecorder.cancelRecording()
        settings = .defaults
        applySettingsToUI()
        notifySettingsChanged()
    }

    @objc private func requestAccessibility() {
        onRequestAccessibility?()
        refreshPermissionUI()
    }

    @objc private func moveToApplications() {
        onMoveToApplications?()
    }

    @objc private func triggerRegionCapture() {
        closeWindow()
        onStartRegion?()
    }

    @objc private func triggerFullScreenCapture() {
        closeWindow()
        onStartFullScreen?()
    }

    @objc private func quitApp() {
        onQuit?()
    }

    @objc private func closeWindow() {
        regionRecorder.cancelRecording()
        fullScreenRecorder.cancelRecording()
        pinClipboardRecorder.cancelRecording()
        copyColorRecorder.cancelRecording()
        window.close()
    }
}

/// Interactive button that captures a single shortcut press when clicked.
private final class ShortcutRecorderButton: NSButton {
    var combo: HotKeyCombo? {
        didSet { updateTitle() }
    }
    var allowsUnmodifiedKeys = false
    var onComboRecorded: ((HotKeyCombo) -> Void)?
    var onRecordingStateChanged: ((Bool) -> Void)?

    private var isRecording = false {
        didSet {
            if oldValue != isRecording {
                updateTitle()
                onRecordingStateChanged?(isRecording)
            }
        }
    }
    private var localKeyMonitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .rounded
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 196).isActive = true
        target = self
        action = #selector(toggleRecording)
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        stopKeyMonitor()
    }

    func cancelRecording() {
        stopKeyMonitor()
        isRecording = false
    }

    @objc private func toggleRecording() {
        if isRecording {
            cancelRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        isRecording = true
        stopKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording else { return event }
            if event.keyCode == UInt16(kVK_Escape) && HotKeyModifiers.from(eventFlags: event.modifierFlags) == 0 {
                self.cancelRecording()
                return nil
            }
            if let recorded = HotKeyCombo(event: event, allowingUnmodifiedKeys: allowsUnmodifiedKeys) {
                self.combo = recorded
                self.cancelRecording()
                self.onComboRecorded?(recorded)
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stopKeyMonitor() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func updateTitle() {
        if isRecording {
            title = "请按下快捷键…（Esc 取消）"
        } else if let combo {
            title = combo.displayString
        } else {
            title = "点击录制快捷键"
        }
    }
}
