import AppKit
import CoreGraphics
import Carbon.HIToolbox

public final class AlmaSnapAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?

    private var triggerSettings: TriggerSettings = .load()
    private var regionHotKey: HotKey?
    private var fullScreenHotKey: HotKey?
    private var pinClipboardHotKey: HotKey?
    private var doubleTapMonitor: DoubleTapMonitor?
    private var settingsWindowController: ShortcutSettingsWindowController?
    private var permissionGuideController: PermissionGuideWindowController?
    private var aboutWindowController: AboutWindowController?

    private var capturingFullScreen = false
    private var isRecordingShortcut = false
    private var isShowingAlert = false
    private var clipboardPinHistories: [String: ClipboardPinHistory] = [:]
    private var clipboardHistoryTimer: Timer?

    internal var launchAtLogin: LaunchAtLoginControlling = SystemLaunchAtLoginController()
    internal var alertHandlerForTesting: ((String, String) -> Void)?
    internal var statusMenuForTesting: NSMenu? { statusMenu }
    internal var hasRegisteredRegionHotKeyForTesting: Bool { regionHotKey != nil }
    internal var hasRegisteredFullScreenHotKeyForTesting: Bool { fullScreenHotKey != nil }
    internal var hasRegisteredPinClipboardHotKeyForTesting: Bool { pinClipboardHotKey != nil }
    internal var isSettingsWindowVisibleForTesting: Bool { settingsWindowController?.isVisible == true }
    internal var isReadyBannerVisibleForTesting: Bool { settingsWindowController?.isReadyBannerVisibleForTesting == true }
    internal var isPermissionGuideVisibleForTesting: Bool { permissionGuideController?.isVisible == true }

    internal static let justRelaunchedAfterPermissionKey = "AlmaSnap.justRelaunchedAfterPermission"

    internal func attachMenuForTesting(_ menu: NSMenu) {
        statusMenu = menu
        rebuildMenu()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()
        setupStatusItem()
        applyTriggerSettings(openGuideIfMissingAccessibility: false)
        startClipboardPinHistoryMonitor()
        SingleInstanceGuard.shared.startWatchingReopenRequests { [weak self] urls in
            self?.handleSingleInstanceHandoff(urls: urls)
        }

        if ApplicationsRelocation.promptAndRelocateIfNeeded() {
            return
        }

        let didJustRelaunch = Self.consumeJustRelaunchedAfterPermissionFlag()

        // When launched as an .app bundle without Screen Recording permission,
        // proactively present the non-modal onboarding guide once.
        if Bundle.main.bundleURL.pathExtension == "app" && !CaptureService.hasPermission() {
            DispatchQueue.main.async { [weak self] in
                self?.openPermissionGuide()
            }
        } else if didJustRelaunch {
            DispatchQueue.main.async { [weak self] in
                self?.openShortcutSettings(showReadyBanner: true)
            }
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        handleReopen(
            hasScreenPermission: CaptureService.hasPermission(),
            isAppBundle: Bundle.main.bundleURL.pathExtension == "app"
        )
        return true
    }

    internal func handleSingleInstanceHandoff(urls: [URL]) {
        if !urls.isEmpty {
            application(NSApp, open: urls)
            return
        }
        handleReopen(
            hasScreenPermission: CaptureService.hasPermission(),
            isAppBundle: Bundle.main.bundleURL.pathExtension == "app"
        )
    }

    internal func handleReopen(hasScreenPermission: Bool, isAppBundle: Bool) {
        guard !OverlayController.shared.isActive else { return }
        if permissionGuideController?.isVisible == true {
            permissionGuideController?.show(doubleTapEnabled: triggerSettings.doubleTapKey != .off)
            return
        }
        if isAppBundle && !hasScreenPermission {
            openPermissionGuide()
            return
        }
        openShortcutSettings(showReadyBanner: false)
    }

    internal static func consumeJustRelaunchedAfterPermissionFlag(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.bool(forKey: justRelaunchedAfterPermissionKey) else { return false }
        defaults.removeObject(forKey: justRelaunchedAfterPermissionKey)
        return true
    }

    /// Install a minimal Edit menu on `NSApp.mainMenu` so standard text editing shortcuts
    /// (⌘C / ⌘V / ⌘X / ⌘A / ⌘Z / ⇧⌘Z) route properly inside inline text fields and the OCR TextEditor.
    internal func setupMainMenu() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")

        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }

    public func applicationDidBecomeActive(_ notification: Notification) {
        doubleTapMonitor?.refreshPermissionStatus()
        settingsWindowController?.refreshPermissionUI()
        permissionGuideController?.refreshStatus()
        rebuildMenu()
    }

    /// Support external triggers such as Raycast / BTT / Shortcuts via:
    /// - `almasnap://capture` (or `almasnap://region`)
    /// - `almasnap://fullscreen`
    /// - `almasnap://pin` (pin clipboard history, newest copy first)
    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard url.scheme?.lowercased() == "almasnap" else { continue }
            let action = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
            switch action {
            case "", "capture", "region":
                startRegion()
                return
            case "fullscreen", "full":
                startFullScreen()
                return
            case "pin", "pin-clipboard", "clipboard":
                pinFromClipboard()
                return
            default:
                break
            }
        }
    }

    public func menuWillOpen(_ menu: NSMenu) {
        doubleTapMonitor?.refreshPermissionStatus()
        permissionGuideController?.refreshStatus()
        rebuildMenu()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            if let img = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "AlmaSnap") {
                let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
                button.image = img.withSymbolConfiguration(cfg)
                button.image?.isTemplate = true
            }
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusMenu = menu
        statusItem = item
        rebuildMenu()
    }

    private func rebuildMenu() {
        guard let menu = statusMenu else { return }
        menu.removeAllItems()

        statusItem?.button?.toolTip = "AlmaSnap 截图（\(triggerSettings.regionTriggerSummary)）"

        let regionTitle = "区域截图        \(triggerSettings.regionTriggerSummary)"
        let region = NSMenuItem(title: regionTitle, action: #selector(startRegion), keyEquivalent: "")
        region.target = self
        menu.addItem(region)

        let fullSuffix = triggerSettings.fullScreenHotKey?.displayString ?? "未设置"
        let full = NSMenuItem(title: "全屏截图并复制  \(fullSuffix)", action: #selector(startFullScreen), keyEquivalent: "")
        full.target = self
        menu.addItem(full)

        let pinSuffix = triggerSettings.pinClipboardHotKey?.displayString ?? "未设置"
        let pinClipboard = NSMenuItem(title: "从剪贴板贴图    \(pinSuffix)", action: #selector(pinFromClipboard), keyEquivalent: "")
        pinClipboard.target = self
        menu.addItem(pinClipboard)

        if !CaptureService.hasPermission() {
            let screenWarn = NSMenuItem(
                title: "⚠️ 缺少屏幕录制权限，点击前往设置…",
                action: #selector(openPermissionGuide),
                keyEquivalent: ""
            )
            screenWarn.target = self
            menu.addItem(screenWarn)
        }

        if triggerSettings.doubleTapKey != .off && !DoubleTapMonitor.hasAccessibilityPermission() {
            let axWarn = NSMenuItem(
                title: "⚠️ 启用\(triggerSettings.doubleTapKey.shortLabel)双击需「辅助功能」，点击前往设置…",
                action: #selector(openPermissionGuide),
                keyEquivalent: ""
            )
            axWarn.target = self
            menu.addItem(axWarn)
        }

        if !isRecordingShortcut && triggerSettings.regionHotKey != nil && regionHotKey == nil {
            let hkWarn = NSMenuItem(
                title: "⚠️ 区域组合键注册失败，点击修改…",
                action: #selector(openShortcutSettings),
                keyEquivalent: ""
            )
            hkWarn.target = self
            menu.addItem(hkWarn)
        }

        menu.addItem(.separator())

        // Quick-switch submenu for double-tap modifier
        let doubleTapParent = NSMenuItem(title: "双击修饰键触发", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for option in DoubleTapKey.allCases {
            let item = NSMenuItem(title: option.displayName, action: #selector(selectDoubleTapKey(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = (triggerSettings.doubleTapKey == option) ? .on : .off
            sub.addItem(item)
        }
        doubleTapParent.submenu = sub
        menu.addItem(doubleTapParent)

        let shortcutSettings = NSMenuItem(title: "快捷键设置…", action: #selector(openShortcutSettings), keyEquivalent: ",")
        shortcutSettings.target = self
        menu.addItem(shortcutSettings)

        let launchStatus = launchAtLogin.status
        let launchItem = NSMenuItem(title: launchStatus.menuTitle, action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchItem.target = self
        launchItem.state = launchStatus.menuState
        menu.addItem(launchItem)

        menu.addItem(.separator())

        if ApplicationsRelocation.shouldOfferMoveBanner(for: Bundle.main.bundleURL) {
            let moveItem = NSMenuItem(
                title: "移到“应用程序”文件夹…",
                action: #selector(moveToApplications),
                keyEquivalent: ""
            )
            moveItem.target = self
            menu.addItem(moveItem)
        }

        let perm = NSMenuItem(title: "权限引导…", action: #selector(openPermissionGuide), keyEquivalent: "")
        perm.target = self
        menu.addItem(perm)

        let dir = NSMenuItem(title: "打开上次保存目录", action: #selector(openSaveFolder), keyEquivalent: "")
        dir.target = self
        menu.addItem(dir)

        menu.addItem(.separator())

        let about = NSMenuItem(title: "关于 AlmaSnap…", action: #selector(openAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        let quit = NSMenuItem(title: "退出 AlmaSnap", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func unregisterHotKeys() {
        regionHotKey?.invalidate()
        regionHotKey = nil
        fullScreenHotKey?.invalidate()
        fullScreenHotKey = nil
        pinClipboardHotKey?.invalidate()
        pinClipboardHotKey = nil
    }

    private func registerHotKeys() {
        unregisterHotKeys()
        if let combo = triggerSettings.regionHotKey {
            regionHotKey = HotKey(combo: combo) { [weak self] in
                guard let self, !self.shouldSuppressTriggers() else { return }
                self.startRegion()
            }
        }
        if let combo = triggerSettings.fullScreenHotKey {
            fullScreenHotKey = HotKey(combo: combo) { [weak self] in
                guard let self, !self.shouldSuppressTriggers() else { return }
                self.startFullScreen()
            }
        }
        if let combo = triggerSettings.pinClipboardHotKey {
            pinClipboardHotKey = HotKey(combo: combo) { [weak self] in
                guard let self, !self.shouldSuppressTriggers() else { return }
                self.pinFromClipboard()
            }
        }
    }

    internal func setShortcutRecording(_ recording: Bool) {
        isRecordingShortcut = recording
        if recording {
            // Temporarily unregister Carbon hotkeys so the recorder can capture currently-bound combos.
            unregisterHotKeys()
        } else {
            registerHotKeys()
            settingsWindowController?.updateRegistrationStatus(
                regionRegistered: regionHotKey != nil,
                fullScreenRegistered: fullScreenHotKey != nil,
                pinClipboardRegistered: pinClipboardHotKey != nil
            )
            rebuildMenu()
        }
    }

    internal func applyTriggerSettingsForTesting(_ settings: TriggerSettings) {
        triggerSettings = settings
        applyTriggerSettings(openGuideIfMissingAccessibility: false)
    }

    private func applyTriggerSettings(openGuideIfMissingAccessibility: Bool) {
        // 1. Re-register Carbon global hotkeys (unless paused while recording a new shortcut)
        if isRecordingShortcut {
            unregisterHotKeys()
        } else {
            registerHotKeys()
        }

        // 2. Configure double-tap modifier monitor
        if doubleTapMonitor == nil {
            let monitor = DoubleTapMonitor(target: triggerSettings.doubleTapKey) { [weak self] in
                guard let self, !self.shouldSuppressTriggers() else { return }
                self.startRegion()
            }
            monitor.shouldIgnore = { [weak self] in
                guard let self else { return true }
                return self.shouldSuppressTriggers()
                    || self.capturingFullScreen
                    || OverlayController.shared.isActive
            }
            monitor.onPermissionStateChanged = { [weak self] _ in
                DispatchQueue.main.async {
                    self?.settingsWindowController?.refreshPermissionUI()
                    self?.permissionGuideController?.refreshStatus()
                    self?.rebuildMenu()
                }
            }
            doubleTapMonitor = monitor
            monitor.start()
        } else {
            doubleTapMonitor?.target = triggerSettings.doubleTapKey
        }

        if openGuideIfMissingAccessibility,
           triggerSettings.doubleTapKey != .off,
           !DoubleTapMonitor.hasAccessibilityPermission() {
            openPermissionGuide()
        }

        settingsWindowController?.updateRegistrationStatus(
            regionRegistered: regionHotKey != nil,
            fullScreenRegistered: fullScreenHotKey != nil,
            pinClipboardRegistered: pinClipboardHotKey != nil
        )
        settingsWindowController?.refreshPermissionUI()
        permissionGuideController?.refreshStatus()
        rebuildMenu()
    }

    private func shouldSuppressTriggers() -> Bool {
        isRecordingShortcut
            || isShowingAlert
            || ExportService.isPresentingSavePanel
            || OverlayController.shared.isPresentingSavePanel
            || (permissionGuideController?.isVisible == true)
    }

    @objc private func selectDoubleTapKey(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let key = DoubleTapKey(rawValue: raw) else { return }
        triggerSettings.doubleTapKey = key
        triggerSettings.save()
        applyTriggerSettings(openGuideIfMissingAccessibility: key != .off)
    }

    @objc private func openShortcutSettings() {
        openShortcutSettings(showReadyBanner: false)
    }

    internal func openShortcutSettings(showReadyBanner: Bool = false) {
        if settingsWindowController == nil {
            let controller = ShortcutSettingsWindowController(settings: triggerSettings)
            controller.onSettingsChanged = { [weak self] updated in
                guard let self else { return }
                let turnedOnDoubleTap = self.triggerSettings.doubleTapKey == .off && updated.doubleTapKey != .off
                self.triggerSettings = updated
                updated.save()
                self.applyTriggerSettings(openGuideIfMissingAccessibility: turnedOnDoubleTap)
            }
            controller.onRecordingStateChanged = { [weak self] recording in
                self?.setShortcutRecording(recording)
            }
            controller.onRequestAccessibility = { [weak self] in
                self?.openPermissionGuide()
            }
            controller.onMoveToApplications = {
                ApplicationsRelocation.performMoveAndRelaunch()
            }
            controller.onStartRegion = { [weak self] in
                self?.startRegion()
            }
            controller.onStartFullScreen = { [weak self] in
                self?.startFullScreen()
            }
            controller.onQuit = {
                NSApp.terminate(nil)
            }
            controller.onClosed = { [weak self, weak controller] in
                DispatchQueue.main.async {
                    guard let self, self.settingsWindowController === controller else { return }
                    self.settingsWindowController = nil
                }
            }
            settingsWindowController = controller
        }
        settingsWindowController?.show(
            settings: triggerSettings,
            regionRegistered: regionHotKey != nil,
            fullScreenRegistered: fullScreenHotKey != nil,
            pinClipboardRegistered: pinClipboardHotKey != nil,
            showReadyBanner: showReadyBanner
        )
    }

    @objc public func openPermissionGuide() {
        if permissionGuideController == nil {
            let guide = PermissionGuideWindowController()
            guide.onMoveToApplications = {
                ApplicationsRelocation.performMoveAndRelaunch()
            }
            guide.onRelaunch = { [weak self] in
                self?.relaunchSelf()
            }
            guide.onStatusRefreshed = { [weak self] in
                self?.doubleTapMonitor?.refreshPermissionStatus()
                self?.settingsWindowController?.refreshPermissionUI()
                self?.rebuildMenu()
            }
            guide.onClosed = { [weak self, weak guide] in
                self?.doubleTapMonitor?.resetDetector()
                self?.doubleTapMonitor?.refreshPermissionStatus()
                self?.rebuildMenu()
                DispatchQueue.main.async {
                    guard let self, self.permissionGuideController === guide else { return }
                    self.permissionGuideController = nil
                }
            }
            permissionGuideController = guide
        }
        permissionGuideController?.show(doubleTapEnabled: triggerSettings.doubleTapKey != .off)
    }

    @objc public func openAbout() {
        if aboutWindowController == nil {
            let controller = AboutWindowController()
            controller.onClosed = { [weak self, weak controller] in
                DispatchQueue.main.async {
                    guard let self, self.aboutWindowController === controller else { return }
                    self.aboutWindowController = nil
                }
            }
            aboutWindowController = controller
        }
        aboutWindowController?.show()
    }

    @objc public func startRegion() {
        guard !isShowingAlert, !capturingFullScreen, !ExportService.isPresentingSavePanel, !OverlayController.shared.isActive else { return }
        guard ensurePermission() else { return }
        OverlayController.shared.onError = { [weak self] msg in
            self?.showAlert(title: "截图失败", message: msg)
        }
        OverlayController.shared.onFinish = { [weak self] in
            self?.doubleTapMonitor?.resetDetector()
        }
        OverlayController.shared.onOCR = nil
        OverlayController.shared.start()
    }

    @objc public func startFullScreen() {
        guard !isShowingAlert, !capturingFullScreen, !ExportService.isPresentingSavePanel, !OverlayController.shared.isActive else { return }
        guard ensurePermission() else { return }
        capturingFullScreen = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.capturingFullScreen = false }
            do {
                let primary = try await CaptureService.capturePrimaryDisplay()
                OverlayController.shared.rememberCapturePlacement(
                    rectCG: primary.frameCG,
                    pixelWidth: primary.image.width,
                    pixelHeight: primary.image.height
                )
                ExportService.copyToPasteboard(primary.image)
            } catch {
                self.showAlert(title: "截图失败", message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    /// Pin clipboard history into a floating PinWindow, newest copy first, then older copies.
    /// Bypasses the screen-capture overlay (no Screen Recording permission needed).
    @objc public func pinFromClipboard() {
        _ = pinFromPasteboard(.general, beepOnEmpty: true)
    }

    internal func recordClipboardPinHistory(_ pasteboard: NSPasteboard = .general) {
        clipboardPinHistory(for: pasteboard).observe(pasteboard)
    }

    private func clipboardPinHistory(for pasteboard: NSPasteboard) -> ClipboardPinHistory {
        let key = pasteboard.name.rawValue
        if let existing = clipboardPinHistories[key] {
            return existing
        }
        let created = ClipboardPinHistory()
        clipboardPinHistories[key] = created
        return created
    }

    private func startClipboardPinHistoryMonitor() {
        recordClipboardPinHistory(.general)
        clipboardHistoryTimer?.invalidate()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.recordClipboardPinHistory(.general)
        }
        RunLoop.main.add(timer, forMode: .common)
        clipboardHistoryTimer = timer
    }

    public func applicationWillTerminate(_ notification: Notification) {
        clipboardHistoryTimer?.invalidate()
        clipboardHistoryTimer = nil
    }

    @discardableResult
    internal func pinFromPasteboard(
        _ pasteboard: NSPasteboard = .general,
        beepOnEmpty: Bool = true
    ) -> PinWindowController? {
        guard !isShowingAlert, !ExportService.isPresentingSavePanel, !OverlayController.shared.isActive else {
            return nil
        }
        let history = clipboardPinHistory(for: pasteboard)
        history.observe(pasteboard)
        guard let item = history.popNext() else {
            if beepOnEmpty {
                NSSound.beep()
            }
            return nil
        }
        let mouseLoc = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.main?.frame.height
            ?? 1080
        let previewScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let screenScale = previewScreen?.backingScaleFactor ?? 2

        let image: CGImage
        let pinnedText: String?
        switch item.kind {
        case .image(let pngData, _, _):
            guard let clipboardImage = ExportService.imageFromEncodedData(pngData) else {
                if beepOnEmpty {
                    NSSound.beep()
                }
                return nil
            }
            image = clipboardImage
            pinnedText = nil
        case .text(let text):
            guard let rendered = ExportService.imageFromPinnedText(text, scale: screenScale) else {
                if beepOnEmpty {
                    NSSound.beep()
                }
                return nil
            }
            image = rendered
            pinnedText = text
        }

        let mouseCG = CGPoint(x: mouseLoc.x, y: primaryHeight - mouseLoc.y)
        let remembered = OverlayController.shared.lastCapturePlacement
        let useRememberedOrigin = remembered.map { placement in
            placement.pixelWidth == image.width && placement.pixelHeight == image.height
        } ?? false
        let preferredOrigin = useRememberedOrigin ? remembered?.rectCG.origin : mouseCG

        let targetScreen: NSScreen?
        if useRememberedOrigin, let origin = preferredOrigin {
            targetScreen = NSScreen.screens.first(where: { screen in
                cgRect(fromAppKit: screen.frame, primaryHeight: primaryHeight).contains(origin)
            }) ?? NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
        } else {
            targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
        }
        let resolvedScreen = targetScreen ?? NSScreen.main ?? NSScreen.screens.first
        let visibleAppKit = resolvedScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visibleCG = cgRect(fromAppKit: visibleAppKit, primaryHeight: primaryHeight)
        let resolvedScale = resolvedScreen?.backingScaleFactor ?? screenScale

        let existingOrigins: [CGPoint] = Thread.isMainThread
            ? MainActor.assumeIsolated {
                PinWindowController.activeImageRectsCG(primaryHeight: primaryHeight).values.map(\.origin)
            }
            : []

        let rectCG = clipboardPinRectCG(
            pixelWidth: image.width,
            pixelHeight: image.height,
            screenVisibleFrameCG: visibleCG,
            screenScale: resolvedScale,
            existingOriginsCG: existingOrigins,
            preferredOriginCG: preferredOrigin
        )

        let controller = PinWindowController(
            image: image,
            atScreenRect: rectCG,
            primaryHeight: primaryHeight,
            pinnedText: pinnedText
        )
        controller.show()
        PinWindowController.retain(controller)
        return controller
    }

    @objc private func openSaveFolder() {
        NSWorkspace.shared.open(ExportService.preferredSaveDirectory())
    }

    @objc private func moveToApplications() {
        ApplicationsRelocation.performMoveAndRelaunch()
    }

    @objc internal func toggleLaunchAtLogin() {
        guard launchAtLogin.isSupportedInCurrentRuntime else {
            showAlert(
                title: "无法设置登录时自动启动",
                message: "请通过打包后的 AlmaSnap.app 启动后再开启「登录时自动启动」。"
            )
            rebuildMenu()
            return
        }

        let currentStatus = launchAtLogin.status
        do {
            switch currentStatus {
            case .enabled:
                try launchAtLogin.unregister()
            case .requiresApproval:
                try? launchAtLogin.register()
                if launchAtLogin.status == .requiresApproval {
                    launchAtLogin.openSystemSettings()
                }
            case .notRegistered, .notFound:
                try launchAtLogin.register()
                if launchAtLogin.status == .requiresApproval {
                    launchAtLogin.openSystemSettings()
                }
            }
        } catch {
            showAlert(
                title: "设置登录时自动启动失败",
                message: "\(error.localizedDescription)\n\n也可以在「系统设置 → 通用 → 登录项」中手动管理 AlmaSnap。"
            )
        }
        rebuildMenu()
    }

    private func ensurePermission() -> Bool {
        if CaptureService.hasPermission() { return true }
        openPermissionGuide()
        return false
    }

    private func relaunchSelf() {
        UserDefaults.standard.set(true, forKey: Self.justRelaunchedAfterPermissionKey)
        UserDefaults.standard.synchronize()
        ApplicationsRelocation.relaunchAndTerminate()
    }

    private func showAlert(title: String, message: String) {
        if let alertHandlerForTesting {
            alertHandlerForTesting(title, message)
            return
        }
        guard !isShowingAlert else { return }
        isShowingAlert = true
        defer {
            isShowingAlert = false
            doubleTapMonitor?.resetDetector()
        }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.alertStyle = .informational
        a.addButton(withTitle: "好")
        a.runModal()
    }
}
