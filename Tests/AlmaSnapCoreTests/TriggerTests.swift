import AppKit
import Carbon.HIToolbox
import XCTest
@testable import AlmaSnapCore

final class TriggerTests: XCTestCase {
    private let leftCmd = UInt16(kVK_Command)
    private let rightCmd = UInt16(kVK_RightCommand)
    private let leftOpt = UInt16(kVK_Option)
    private let rightOpt = UInt16(kVK_RightOption)

    func testDoubleTapCommandTriggersOnCleanDoubleTap() {
        var detector = DoubleTapDetector(target: .command)
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.00))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.08))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.20))
        XCTAssertTrue(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.28))
    }

    func testDoubleTapCommandAcceptsRightCommandToo() {
        var detector = DoubleTapDetector(target: .command)
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: rightCmd, flags: .command, timestamp: 2.00))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: rightCmd, flags: [], timestamp: 2.06))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: rightCmd, flags: .command, timestamp: 2.18))
        XCTAssertTrue(detector.handleFlagsChanged(keyCode: rightCmd, flags: [], timestamp: 2.24))
    }

    func testRightCommandOnlyIgnoresLeftCommand() {
        var detector = DoubleTapDetector(target: .rightCommand)
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.00))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.06))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.15))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.20))

        XCTAssertFalse(detector.handleFlagsChanged(keyCode: rightCmd, flags: .command, timestamp: 2.00))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: rightCmd, flags: [], timestamp: 2.06))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: rightCmd, flags: .command, timestamp: 2.16))
        XCTAssertTrue(detector.handleFlagsChanged(keyCode: rightCmd, flags: [], timestamp: 2.22))
    }

    func testCopyPasteShortcutsDoNotFalseTrigger() {
        var detector = DoubleTapDetector(target: .command)
        // ⌘C
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.00))
        detector.handleInterrupt(timestamp: 1.04) // 'C' keyDown
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.09))
        // Immediately followed by ⌘V
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.18))
        detector.handleInterrupt(timestamp: 1.21) // 'V' keyDown
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.26))
    }

    func testInterruptBetweenTapsCancelsSequence() {
        var detector = DoubleTapDetector(target: .command)
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.00))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.05))
        // Mouse click or key press between taps
        detector.handleInterrupt(timestamp: 1.12)
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.18))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.24))
    }

    func testLongHoldDoesNotTrigger() {
        var detector = DoubleTapDetector(target: .command, maxHoldDuration: 0.35, maxTapGap: 0.35)
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.00))
        // Held for 0.50s -> should cancel first tap
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.50))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.60))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.65))
    }

    func testSlowGapStartsFreshSequenceSoImmediateNextTapTriggers() {
        var detector = DoubleTapDetector(target: .command, maxHoldDuration: 0.35, maxTapGap: 0.35)
        // First stray tap
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.00))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.05))
        // 1 second later: user performs an intentional double-tap
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 2.05))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 2.11))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 2.22))
        XCTAssertTrue(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 2.28))
    }

    func testMultiModifierComboDoesNotTrigger() {
        var detector = DoubleTapDetector(target: .command)
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.00))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftOpt, flags: [.command, .option], timestamp: 1.04))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftOpt, flags: .command, timestamp: 1.09))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.12))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.20))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.25))
    }

    func testCooldownPreventsTripleTapDoubleTrigger() {
        var detector = DoubleTapDetector(target: .command, cooldown: 0.45)
        // First double-tap triggers at 1.25
        _ = detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.00)
        _ = detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.05)
        _ = detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.18)
        XCTAssertTrue(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.25))

        // Immediate extra taps inside cooldown must not re-trigger
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.35))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.40))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.48))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.52))
    }

    func testCapsLockEnabledDoesNotBreakDoubleTap() {
        var detector = DoubleTapDetector(target: .option)
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: rightOpt, flags: [.option, .capsLock], timestamp: 1.00))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: rightOpt, flags: [.capsLock], timestamp: 1.06))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: rightOpt, flags: [.option, .capsLock], timestamp: 1.16))
        XCTAssertTrue(detector.handleFlagsChanged(keyCode: rightOpt, flags: [.capsLock], timestamp: 1.22))
    }

    func testOffTargetNeverTriggers() {
        var detector = DoubleTapDetector(target: .off)
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.00))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.05))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: .command, timestamp: 1.15))
        XCTAssertFalse(detector.handleFlagsChanged(keyCode: leftCmd, flags: [], timestamp: 1.20))
    }

    func testHotKeyComboDisplayStrings() {
        XCTAssertEqual(HotKeyCombo.defaultRegion.displayString, "⌥⇧A")
        XCTAssertEqual(HotKeyCombo.defaultFullScreen.displayString, "⌥⇧⌘A")
        XCTAssertEqual(HotKeyCombo.defaultPinClipboard.displayString, "⌥⌘V")
        XCTAssertEqual(HotKeyCombo.defaultCopyColor.displayString, "S")
        XCTAssertEqual(
            HotKeyCombo(keyCode: UInt32(kVK_F13), modifiers: 0).displayString,
            "F13"
        )
        XCTAssertEqual(
            HotKeyCombo(keyCode: UInt32(kVK_ANSI_4), modifiers: UInt32(optionKey | shiftKey)).displayString,
            "⌥⇧4"
        )
    }

    func testTriggerSettingsPersistenceRoundTrip() throws {
        let suiteName = "com.almasnap.tests.trigger.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated UserDefaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Defaults when empty
        let initial = TriggerSettings.load(from: defaults)
        XCTAssertEqual(initial, .defaults)
        XCTAssertEqual(initial.doubleTapKey, .command)
        XCTAssertEqual(initial.regionHotKey, .defaultRegion)
        XCTAssertEqual(initial.pinClipboardHotKey, .defaultPinClipboard)
        XCTAssertEqual(initial.copyColorHotKey, .defaultCopyColor)
        XCTAssertEqual(initial.regionTriggerSummary, "⌘⌘ / ⌥⇧A")

        // Save custom settings including explicitly cleared pinClipboardHotKey = nil
        let custom = TriggerSettings(
            doubleTapKey: .rightOption,
            regionHotKey: nil,
            fullScreenHotKey: HotKeyCombo(keyCode: UInt32(kVK_F14), modifiers: 0),
            pinClipboardHotKey: nil,
            copyColorHotKey: nil
        )
        custom.save(to: defaults)

        let loaded = TriggerSettings.load(from: defaults)
        XCTAssertEqual(loaded, custom)
        XCTAssertNil(loaded.pinClipboardHotKey, "Explicitly cleared pinClipboardHotKey must stay nil across reloads")
        XCTAssertNil(loaded.copyColorHotKey, "Explicitly cleared copyColorHotKey must stay nil across reloads")
        XCTAssertEqual(loaded.regionTriggerSummary, "右⌥⌥")

        // Legacy v0.1.1 JSON without `pinClipboardHotKey` key upgrades seamlessly to default ⌥⌘V
        let legacyJSON = #"{"doubleTapKey":"option","regionHotKey":{"keyCode":0,"modifiers":2560},"fullScreenHotKey":null}"#
        let decodedLegacy = try JSONDecoder().decode(TriggerSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.doubleTapKey, .option)
        XCTAssertEqual(decodedLegacy.regionHotKey, HotKeyCombo(keyCode: 0, modifiers: 2560))
        XCTAssertNil(decodedLegacy.fullScreenHotKey)
        XCTAssertEqual(decodedLegacy.pinClipboardHotKey, .defaultPinClipboard)
        XCTAssertEqual(decodedLegacy.copyColorHotKey, .defaultCopyColor)
    }

    func testPermissionGuidePanelFloatsAndStaysVisibleOnDeactivate() {
        let fakeAppURL = URL(fileURLWithPath: "/Applications/AlmaSnap.app")
        let guide = PermissionGuideWindowController(appURL: fakeAppURL)

        XCTAssertEqual(guide.panel.level, .floating)
        XCTAssertFalse(guide.panel.hidesOnDeactivate, "Guide panel must stay visible when user clicks System Settings")
        XCTAssertEqual(guide.appURL, fakeAppURL)

        // Ensure UI refresh returns true only when permission status actually changes
        _ = guide.refreshStatus(screenGranted: false, accessibilityGranted: false)
        XCTAssertFalse(guide.refreshStatus(screenGranted: false, accessibilityGranted: false))
        XCTAssertTrue(guide.refreshStatus(screenGranted: true, accessibilityGranted: false))
        XCTAssertFalse(guide.refreshStatus(screenGranted: true, accessibilityGranted: false))
        XCTAssertTrue(guide.refreshStatus(screenGranted: true, accessibilityGranted: true))
        XCTAssertFalse(guide.refreshStatus(screenGranted: true, accessibilityGranted: true))
    }

    func testPermissionGuideCentersOnScreenAndClampsToVisibleFrame() {
        let size = NSSize(width: 444, height: 296)
        let screenFrame = NSRect(x: 100, y: 0, width: 1728, height: 1117)
        let visibleFrame = NSRect(x: 100, y: 70, width: 1728, height: 1010)

        let origin = PermissionGuideWindowController.centeredOrigin(
            for: size,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        XCTAssertEqual(origin.x, screenFrame.midX - size.width / 2, accuracy: 0.5)
        XCTAssertEqual(origin.y, screenFrame.midY - size.height / 2, accuracy: 0.5)

        // When a screen is smaller or dock takes extra space, origin stays inside visibleFrame
        let tightVisible = NSRect(x: 0, y: 380, width: 500, height: 420)
        let clamped = PermissionGuideWindowController.centeredOrigin(
            for: size,
            screenFrame: NSRect(x: 0, y: 0, width: 500, height: 900),
            visibleFrame: tightVisible
        )
        XCTAssertGreaterThanOrEqual(clamped.y, tightVisible.minY)
        XCTAssertLessThanOrEqual(clamped.y + size.height, tightVisible.maxY)

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let fakeAppURL = URL(fileURLWithPath: "/Applications/AlmaSnap.app")
            let guide = PermissionGuideWindowController(appURL: fakeAppURL)
            guide.centerOnScreen(screen: screen)
            let expected = PermissionGuideWindowController.centeredOrigin(
                for: guide.panel.frame.size,
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame
            )
            XCTAssertGreaterThan(guide.panel.frame.width, 400)
            XCTAssertGreaterThan(guide.panel.frame.height, 200)
            XCTAssertEqual(guide.panel.frame.origin.x, expected.x, accuracy: 0.5)
            XCTAssertEqual(guide.panel.frame.origin.y, expected.y, accuracy: 0.5)

            // Verify show() + async SwiftUI preferredContentSize pass keeps the panel centered.
            guide.show(doubleTapEnabled: true)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            let actualScreen = guide.panel.screen ?? screen
            let postLayoutExpected = PermissionGuideWindowController.centeredOrigin(
                for: guide.panel.frame.size,
                screenFrame: actualScreen.frame,
                visibleFrame: actualScreen.visibleFrame
            )
            XCTAssertGreaterThan(guide.panel.frame.width, 400)
            XCTAssertGreaterThan(guide.panel.frame.height, 200)
            XCTAssertEqual(guide.panel.frame.origin.x, postLayoutExpected.x, accuracy: 1.0)
            XCTAssertEqual(guide.panel.frame.origin.y, postLayoutExpected.y, accuracy: 1.0)
            guide.close()
        }
    }

    func testPermissionGuideFooterCopyIsUnambiguous() {
        XCTAssertEqual(
            PermissionGuideWindowController.revealInFinderTitleForTesting,
            "在 Finder 中显示应用位置"
        )
    }

    func testApplicationsRelocationDetectionAndRepoExclusion() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("AlmaSnapRelocTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let fakeHome = tempRoot.appendingPathComponent("Home", isDirectory: true)
        let downloadsApp = fakeHome.appendingPathComponent("Downloads/AlmaSnap.app", isDirectory: true)
        let desktopApp = fakeHome.appendingPathComponent("Desktop/AlmaSnap.app", isDirectory: true)
        let userAppsApp = fakeHome.appendingPathComponent("Applications/AlmaSnap.app", isDirectory: true)
        let systemAppsApp = URL(fileURLWithPath: "/Applications/AlmaSnap.app", isDirectory: true)
        let dmgApp = URL(fileURLWithPath: "/Volumes/AlmaSnap/AlmaSnap.app", isDirectory: true)
        let translocatedApp = URL(fileURLWithPath: "/private/var/folders/rw/abc/T/AppTranslocation/UUID/d/AlmaSnap.app", isDirectory: true)

        XCTAssertTrue(ApplicationsRelocation.shouldOfferMoveBanner(for: downloadsApp, homeDirectory: fakeHome))
        XCTAssertTrue(ApplicationsRelocation.shouldOfferMoveBanner(for: desktopApp, homeDirectory: fakeHome))
        XCTAssertTrue(ApplicationsRelocation.shouldOfferMoveBanner(for: dmgApp, homeDirectory: fakeHome))
        XCTAssertTrue(ApplicationsRelocation.shouldOfferMoveBanner(for: translocatedApp, homeDirectory: fakeHome))

        XCTAssertFalse(ApplicationsRelocation.shouldOfferMoveBanner(for: systemAppsApp, homeDirectory: fakeHome))
        XCTAssertFalse(ApplicationsRelocation.shouldOfferMoveBanner(for: userAppsApp, homeDirectory: fakeHome))
        XCTAssertFalse(ApplicationsRelocation.shouldOfferMoveBanner(
            for: downloadsApp,
            homeDirectory: fakeHome,
            environment: ["ALMASNAP_SKIP_MOVE_PROMPT": "1"]
        ))

        // Any .app outside /Applications (including dist/AlmaSnap.app or Documents) should offer the move prompt
        let repoRoot = fakeHome.appendingPathComponent("Desktop/code/AlmaSnap", isDirectory: true)
        let repoDistApp = repoRoot.appendingPathComponent("dist/AlmaSnap.app", isDirectory: true)
        try fm.createDirectory(at: repoDistApp, withIntermediateDirectories: true)
        try Data("package".utf8).write(to: repoRoot.appendingPathComponent("Package.swift"))
        XCTAssertTrue(ApplicationsRelocation.shouldOfferMoveBanner(for: repoDistApp, homeDirectory: fakeHome))
        XCTAssertTrue(ApplicationsRelocation.isInsideRepositoryBuild(repoDistApp))

        // Suppression flag suppresses launch prompt without hiding the in-window banner helper
        let suite = "AlmaSnapRelocDefaults-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(ApplicationsRelocation.shouldPromptOnLaunch(for: downloadsApp, defaults: defaults, homeDirectory: fakeHome))
        defaults.set(true, forKey: ApplicationsRelocation.suppressPromptDefaultsKey)
        XCTAssertFalse(ApplicationsRelocation.shouldPromptOnLaunch(for: downloadsApp, defaults: defaults, homeDirectory: fakeHome))
    }

    func testApplicationsRelocationInstallsAndReplacesExistingCopy() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("AlmaSnapInstallTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let fakeHome = tempRoot.appendingPathComponent("Home", isDirectory: true)
        let fakeApps = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let sourceApp = fakeHome.appendingPathComponent("Downloads/AlmaSnap.app", isDirectory: true)
        try fm.createDirectory(at: fakeApps, withIntermediateDirectories: true)
        try fm.createDirectory(at: sourceApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data("new".utf8).write(to: sourceApp.appendingPathComponent("Contents/Info.plist"))

        let existingDest = fakeApps.appendingPathComponent("AlmaSnap.app", isDirectory: true)
        try fm.createDirectory(at: existingDest.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: existingDest.appendingPathComponent("Contents/Info.plist"))

        var strippedURL: URL?
        let installed = try ApplicationsRelocation.installToApplications(
            from: sourceApp,
            systemApplicationsURL: fakeApps,
            userApplicationsURL: fakeHome.appendingPathComponent("Applications", isDirectory: true),
            homeDirectory: fakeHome,
            fileManager: fm,
            removeQuarantine: { strippedURL = $0 }
        )

        XCTAssertEqual(installed.standardizedFileURL, existingDest.standardizedFileURL)
        XCTAssertEqual(strippedURL?.standardizedFileURL, existingDest.standardizedFileURL)
        let copiedData = try Data(contentsOf: installed.appendingPathComponent("Contents/Info.plist"))
        XCTAssertEqual(String(data: copiedData, encoding: .utf8), "new")
        XCTAssertFalse(fm.fileExists(atPath: sourceApp.path), "Downloads copy should be trashed after install")

        // Installing from a local repo dist/AlmaSnap.app must copy without trashing the repo build artifact
        let repoRoot = fakeHome.appendingPathComponent("Desktop/code/AlmaSnap", isDirectory: true)
        let repoDistApp = repoRoot.appendingPathComponent("dist/AlmaSnap.app", isDirectory: true)
        try fm.createDirectory(at: repoDistApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data("package".utf8).write(to: repoRoot.appendingPathComponent("Package.swift"))
        try Data("dist".utf8).write(to: repoDistApp.appendingPathComponent("Contents/Info.plist"))

        let installedFromDist = try ApplicationsRelocation.installToApplications(
            from: repoDistApp,
            systemApplicationsURL: fakeApps,
            userApplicationsURL: fakeHome.appendingPathComponent("Applications", isDirectory: true),
            homeDirectory: fakeHome,
            fileManager: fm,
            removeQuarantine: { _ in }
        )
        let distCopiedData = try Data(contentsOf: installedFromDist.appendingPathComponent("Contents/Info.plist"))
        XCTAssertEqual(String(data: distCopiedData, encoding: .utf8), "dist")
        XCTAssertTrue(fm.fileExists(atPath: repoDistApp.path), "Repo dist/AlmaSnap.app must not be trashed")
    }

    func testApplicationsRelocationCopyFailurePreservesExistingDestination() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("AlmaSnapInstallFailureTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let fakeHome = tempRoot.appendingPathComponent("Home", isDirectory: true)
        let fakeApps = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        try fm.createDirectory(at: fakeApps, withIntermediateDirectories: true)

        let existingDest = fakeApps.appendingPathComponent("AlmaSnap.app", isDirectory: true)
        try fm.createDirectory(at: existingDest.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data("existing".utf8).write(to: existingDest.appendingPathComponent("Contents/Info.plist"))

        let missingSource = fakeHome.appendingPathComponent("Downloads/AlmaSnap.app", isDirectory: true)
        XCTAssertThrowsError(try ApplicationsRelocation.installToApplications(
            from: missingSource,
            systemApplicationsURL: fakeApps,
            userApplicationsURL: fakeHome.appendingPathComponent("Applications", isDirectory: true),
            homeDirectory: fakeHome,
            fileManager: fm,
            removeQuarantine: { _ in }
        ))

        let preservedData = try Data(contentsOf: existingDest.appendingPathComponent("Contents/Info.plist"))
        XCTAssertEqual(String(data: preservedData, encoding: .utf8), "existing")
        let leftovers = try fm.contentsOfDirectory(atPath: fakeApps.path).filter { $0.contains(".staging-") }
        XCTAssertTrue(leftovers.isEmpty, "Failed copy must not leave staging entries behind: \(leftovers)")
    }

    func testApplicationsRelocationBlocksDowngradeAndAllowsSameOrNewerVersion() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("AlmaSnapVersionTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let fakeHome = tempRoot.appendingPathComponent("Home", isDirectory: true)
        let fakeApps = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        try fm.createDirectory(at: fakeApps, withIntermediateDirectories: true)

        func writeBundle(at appURL: URL, version: String, marker: String) throws {
            let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "CFBundleIdentifier": "com.almasnap.test",
                "CFBundleShortVersionString": version
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            try Data(marker.utf8).write(to: contents.appendingPathComponent("Marker"))
        }

        func version(of appURL: URL) throws -> String {
            let data = try Data(contentsOf: appURL.appendingPathComponent("Contents/Info.plist"))
            let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
            return plist?["CFBundleShortVersionString"] as? String ?? ""
        }

        func marker(of appURL: URL) throws -> String {
            let data = try Data(contentsOf: appURL.appendingPathComponent("Contents/Marker"))
            return String(data: data, encoding: .utf8) ?? ""
        }

        let destination = fakeApps.appendingPathComponent("AlmaSnap.app", isDirectory: true)
        try writeBundle(at: destination, version: "0.1.2", marker: "installed")

        let source = tempRoot.appendingPathComponent("Source/AlmaSnap.app", isDirectory: true)
        try writeBundle(at: source, version: "0.1.1", marker: "source-old")

        let install: (URL, Bool) throws -> URL = { sourceURL, allowDowngrade in
            try ApplicationsRelocation.installToApplications(
                from: sourceURL,
                systemApplicationsURL: fakeApps,
                userApplicationsURL: fakeHome.appendingPathComponent("Applications", isDirectory: true),
                homeDirectory: fakeHome,
                fileManager: fm,
                removeQuarantine: { _ in },
                allowDowngrade: allowDowngrade
            )
        }

        XCTAssertThrowsError(try install(source, false)) { error in
            XCTAssertEqual(
                error as? ApplicationsRelocationError,
                .downgradeBlocked(sourceVersion: "0.1.1", installedVersion: "0.1.2")
            )
        }
        XCTAssertEqual(try version(of: destination), "0.1.2")
        XCTAssertEqual(try marker(of: destination), "installed")

        // Same-version reinstall is allowed and replaces the destination.
        try writeBundle(at: source, version: "0.1.2", marker: "source-same")
        XCTAssertEqual(try install(source, false).standardizedFileURL, destination.standardizedFileURL)
        XCTAssertEqual(try marker(of: destination), "source-same")

        // Newer source replaces the older installed copy.
        try writeBundle(at: source, version: "0.1.3", marker: "source-new")
        XCTAssertEqual(try install(source, false).standardizedFileURL, destination.standardizedFileURL)
        XCTAssertEqual(try version(of: destination), "0.1.3")
        XCTAssertEqual(try marker(of: destination), "source-new")
    }

    func testSingleInstanceLockAllowsOnlyOneHolder() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AlmaSnapSingleInstance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let lockURL = directory.appendingPathComponent("instance.lock")
        let first = SingleInstanceGuard(lockURL: lockURL)
        let second = SingleInstanceGuard(lockURL: lockURL)

        XCTAssertTrue(first.tryClaim())
        XCTAssertEqual(first.readLockPID(), ProcessInfo.processInfo.processIdentifier)
        XCTAssertFalse(second.tryClaim(), "A second AlmaSnap process must not acquire the instance lock")

        first.release()
        XCTAssertTrue(second.tryClaim())
        second.release()
    }

    func testSingleInstanceHandoffWritesReopenRequestAndParsesAlmaSnapURLs() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AlmaSnapSingleInstanceHandoff-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let guardInstance = SingleInstanceGuard(lockURL: directory.appendingPathComponent("instance.lock"))
        let capture = URL(string: "almasnap://capture")!
        XCTAssertEqual(
            SingleInstanceGuard.almasnapURLs(in: ["AlmaSnap", "almasnap://pin", "https://example.com"]),
            [URL(string: "almasnap://pin")!]
        )

        try "almasnap://capture\n".write(to: guardInstance.reopenRequestURL, atomically: true, encoding: .utf8)
        var received: [URL] = []
        guardInstance.consumeReopenRequest { received = $0 }
        XCTAssertEqual(received, [capture])
        XCTAssertFalse(FileManager.default.fileExists(atPath: guardInstance.reopenRequestURL.path))
    }

    @MainActor
    func testReopenOpensControlPanelWhenGrantedAndPermissionGuideWhenMissing() {
        _ = NSApplication.shared
        let delegate = AlmaSnapAppDelegate()

        // Missing Screen Recording in .app bundle -> reopen surfaces Permission Guide
        delegate.handleReopen(hasScreenPermission: false, isAppBundle: true)
        XCTAssertTrue(delegate.isPermissionGuideVisibleForTesting)
        XCTAssertFalse(delegate.isSettingsWindowVisibleForTesting)

        // With permission granted -> reopen opens Control/Settings panel without ready banner
        delegate.handleReopen(hasScreenPermission: true, isAppBundle: true)
        // Note: if guide is still visible, reopen keeps focusing guide; once guide closes, reopen opens settings.
        XCTAssertTrue(delegate.isPermissionGuideVisibleForTesting)

        // Fresh delegate with permission already granted
        let grantedDelegate = AlmaSnapAppDelegate()
        grantedDelegate.handleReopen(hasScreenPermission: true, isAppBundle: true)
        XCTAssertTrue(grantedDelegate.isSettingsWindowVisibleForTesting)
        XCTAssertFalse(grantedDelegate.isReadyBannerVisibleForTesting)

        // Relaunch flag is consumed once and ready banner can be shown
        let suite = "AlmaSnapRelaunchFlag-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: AlmaSnapAppDelegate.justRelaunchedAfterPermissionKey)
        XCTAssertTrue(AlmaSnapAppDelegate.consumeJustRelaunchedAfterPermissionFlag(defaults: defaults))
        XCTAssertFalse(AlmaSnapAppDelegate.consumeJustRelaunchedAfterPermissionFlag(defaults: defaults))

        grantedDelegate.openShortcutSettings(showReadyBanner: true)
        XCTAssertTrue(grantedDelegate.isReadyBannerVisibleForTesting)
    }
}
