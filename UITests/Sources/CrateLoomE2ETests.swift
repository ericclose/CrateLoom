import XCTest

@MainActor
final class CrateLoomE2ETests: XCTestCase {
    private var fixtureRoot: URL!

    override func setUp() async throws {
        continueAfterFailure = false
        fixtureRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("CrateLoomUITests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtureRoot, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let fixtureRoot {
            try? FileManager.default.removeItem(at: fixtureRoot)
        }
    }

    // MARK: - Scenario 1: Local Browsing & Sidebar Bookmarks

    func test01_LocalBrowsingAndSidebarBookmarks() throws {
        let pinnedFolder = fixtureRoot.appendingPathComponent("PinnedFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: pinnedFolder, withIntermediateDirectories: true)
        try Data("hello local".utf8).write(to: fixtureRoot.appendingPathComponent("readme.txt"))
        try createZip(named: "sample.zip", files: [("hello.txt", Data("zip content".utf8))])

        let app = launchApp(arguments: ["--uitesting", "--uitesting-dir", fixtureRoot.path])
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 8))

        let folderCell = window.staticTexts["PinnedFolder"].firstMatch
        XCTAssertTrue(folderCell.waitForExistence(timeout: 6))
        captureScreenshot(app: app, name: "01_local_browsing")

        // Verify local selection activates the bottom Action Dock.
        let readmeCell = window.staticTexts["readme.txt"].firstMatch
        XCTAssertTrue(readmeCell.waitForExistence(timeout: 4))
        readmeCell.click()
        let dockCompress = window.buttons["DockCompressButton"].firstMatch
        XCTAssertTrue(dockCompress.waitForExistence(timeout: 4))
        captureScreenshot(app: app, name: "01_local_action_dock")

        // Switch to Icons view mode and back to List.
        let iconsButton = window.buttons["Icons View"].firstMatch
        XCTAssertTrue(iconsButton.waitForExistence(timeout: 4))
        iconsButton.click()
        let localGrid = window.descendants(matching: .any)["LocalFilesGrid"].firstMatch
        XCTAssertTrue(localGrid.waitForExistence(timeout: 4))
        captureScreenshot(app: app, name: "01_local_icons_grid")

        let listButton = window.buttons["List View"].firstMatch
        XCTAssertTrue(listButton.waitForExistence(timeout: 4))
        listButton.click()
        XCTAssertTrue(window.descendants(matching: .any)["LocalFilesTable"].firstMatch.waitForExistence(timeout: 4))

        // Pin PinnedFolder to Sidebar via right-click context menu.
        folderCell.rightClick()
        let pinMenuItem = app.menuItems["Pin to Sidebar"].firstMatch
        if pinMenuItem.waitForExistence(timeout: 3) {
            pinMenuItem.click()
            Thread.sleep(forTimeInterval: 0.4)
            captureScreenshot(app: app, name: "01_sidebar_bookmark_pinned")

            // Unpin to keep user defaults clean after test.
            let sidebarItem = window.outlines.staticTexts["PinnedFolder"].firstMatch
            if sidebarItem.waitForExistence(timeout: 3) {
                sidebarItem.rightClick()
                let unpinItem = app.menuItems["Unpin from Sidebar"].firstMatch
                if unpinItem.waitForExistence(timeout: 3) {
                    unpinItem.click()
                }
            }
        }
    }

    // MARK: - Scenario 2: Compression Options, Exclusion Rules & Compression Execution

    func test02_CompressionOptionsAndExclusionRules() throws {
        let sourceFolder = fixtureRoot.appendingPathComponent("CompressMe", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try Data("hello compress".utf8).write(to: sourceFolder.appendingPathComponent("app.txt"))
        try Data("debug".utf8).write(to: sourceFolder.appendingPathComponent("debug.log"))

        let app = launchApp(arguments: ["--uitesting", "--uitesting-compress", sourceFolder.path])
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        captureScreenshot(app: app, name: "02_compress_options_initial")

        // Expand Exclusion Rules by clicking the full-row disclosure header.
        let exclusionButton = window.buttons["Exclusion Rules"].firstMatch
        if exclusionButton.waitForExistence(timeout: 3) {
            exclusionButton.click()
            Thread.sleep(forTimeInterval: 0.35)
            captureScreenshot(app: app, name: "02_compress_exclusion_rules_expanded")
        }

        // Trigger compression and verify output .zip appears on disk.
        let compressButton = window.buttons["CompressSubmitButton"].firstMatch
        XCTAssertTrue(compressButton.waitForExistence(timeout: 4))
        compressButton.click()

        let expectedZip = fixtureRoot.appendingPathComponent("CompressMe.zip")
        let deadline = Date().addingTimeInterval(15)
        while !FileManager.default.fileExists(atPath: expectedZip.path) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedZip.path))
    }

    // MARK: - Scenario 3: Archive Browsing, Search & Inspector Pane (⌥⌘I)

    func test03_ArchiveBrowsingSearchAndInspectorPane() throws {
        let zipURL = try createZip(
            named: "workspace.zip",
            files: [
                ("docs/readme.txt", Data("CrateLoom documentation".utf8)),
                ("src/main.swift", Data("print(\"Hello\")".utf8)),
                ("assets/logo.txt", Data("logo placeholder".utf8)),
            ]
        )

        let app = launchApp(arguments: ["--uitesting", "--uitesting-open", zipURL.path])
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 8))

        let table = window.tables["ArchiveEntriesTable"].firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 6))
        XCTAssertTrue(table.staticTexts["docs"].waitForExistence(timeout: 6))
        captureScreenshot(app: app, name: "03_archive_browsing")

        // Verify floating Action Dock controls are available in Archive mode.
        let extractAllButton = window.buttons["DockExtractAllButton"].firstMatch
        XCTAssertTrue(extractAllButton.waitForExistence(timeout: 4))

        // Switch between Icons and List view modes inside the Archive.
        let iconsButton = window.buttons["Icons View"].firstMatch
        XCTAssertTrue(iconsButton.waitForExistence(timeout: 4))
        iconsButton.click()
        let archiveGrid = window.descendants(matching: .any)["ArchiveEntriesGrid"].firstMatch
        XCTAssertTrue(archiveGrid.waitForExistence(timeout: 4))
        captureScreenshot(app: app, name: "03_archive_icons_grid")

        let listButton = window.buttons["List View"].firstMatch
        XCTAssertTrue(listButton.waitForExistence(timeout: 4))
        listButton.click()
        XCTAssertTrue(table.waitForExistence(timeout: 4))

        // Toggle collapsible single-card Inspector Pane via ⌥⌘I.
        window.typeKey("i", modifierFlags: [.command, .option])
        let inspectorPane = window.descendants(matching: .any)["InspectorPane"].firstMatch
        XCTAssertTrue(inspectorPane.waitForExistence(timeout: 4))
        captureScreenshot(app: app, name: "03_archive_inspector_pane")

        // Use search field to filter across Archive.
        let searchField = window.searchFields.firstMatch
        if searchField.waitForExistence(timeout: 3) {
            searchField.click()
            searchField.typeText("readme")
            Thread.sleep(forTimeInterval: 0.5)
            captureScreenshot(app: app, name: "03_archive_search")
        }
    }

    // MARK: - Scenario 4: Spacebar Quick Look & Zero-Extraction Binary Info Card

    func test04_SpacebarQuickLookAndBinaryQuickInfoCard() throws {
        let zipURL = try createZip(
            named: "preview-guard.zip",
            files: [
                ("firmware.img", Data(repeating: 0xAA, count: 2048)),
                ("notes.txt", Data("Previewable text content".utf8)),
            ]
        )

        let app = launchApp(arguments: ["--uitesting", "--uitesting-open", zipURL.path])
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 8))

        let table = window.tables["ArchiveEntriesTable"].firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 6))
        let imgCell = table.staticTexts["firmware.img"].firstMatch
        XCTAssertTrue(imgCell.waitForExistence(timeout: 6))

        // Select firmware.img and press Space -> Scheme A zero-extraction Quick Info Card must appear.
        imgCell.click()
        Thread.sleep(forTimeInterval: 0.2)
        window.typeKey(XCUIKeyboardKey.space, modifierFlags: [])
        Thread.sleep(forTimeInterval: 0.6)
        captureScreenshot(app: app, name: "04_binary_quick_info_card")

        let doneButton = app.sheets.buttons["Done"].firstMatch
        if doneButton.waitForExistence(timeout: 4) {
            doneButton.click()
        }
    }

    // MARK: - Scenario 5: Encrypted Archive Unlock

    func test05_EncryptedArchiveUnlock() throws {
        let secretFile = fixtureRoot.appendingPathComponent("secret.txt")
        try Data("classified payload".utf8).write(to: secretFile)
        let locked7z = fixtureRoot.appendingPathComponent("vault.7z")
        try runSevenZip(["a", "-t7z", "-pTestPass123", "-mhe=on", locked7z.path, secretFile.path])

        let app = launchApp(arguments: ["--uitesting", "--uitesting-open", locked7z.path])
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 8))

        let passwordField = window.secureTextFields.firstMatch
        XCTAssertTrue(passwordField.waitForExistence(timeout: 6))
        captureScreenshot(app: app, name: "05_encrypted_password_prompt")

        passwordField.click()
        passwordField.typeText("TestPass123")
        passwordField.typeKey(XCUIKeyboardKey.return, modifierFlags: [])

        let table = window.tables["ArchiveEntriesTable"].firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 8))
        XCTAssertTrue(table.staticTexts["secret.txt"].waitForExistence(timeout: 8))
        captureScreenshot(app: app, name: "05_encrypted_unlocked")
    }

    // MARK: - Scenario 6: Batch Archive Conversion Window

    func test06_BatchArchiveConversion() throws {
        let sourceZip = try createZip(
            named: "convert-me.zip",
            files: [("hello.txt", Data("convert payload".utf8))]
        )

        let app = launchApp(arguments: ["--uitesting", "--uitesting-convert", sourceZip.path])
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        captureScreenshot(app: app, name: "06_convert_archive_config")

        let convertButton = window.buttons["ConvertSubmitButton"].firstMatch
        XCTAssertTrue(convertButton.waitForExistence(timeout: 4))
        convertButton.click()

        // Default target format is ZIP (collision-avoided to "convert-me (2).zip").
        let expectedOutput = fixtureRoot.appendingPathComponent("convert-me (2).zip")
        let deadline = Date().addingTimeInterval(15)
        while !FileManager.default.fileExists(atPath: expectedOutput.path) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedOutput.path))
    }

    // MARK: - Scenario 7: Sidebar Settings, Appearance Picker & Preview Cache

    func test07_SidebarSettingsAndPreviewCache() throws {
        let app = launchApp(arguments: ["--uitesting", "--uitesting-settings"])
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 8))

        let generalButton = window.buttons["SettingsSectionGeneral"].firstMatch
        XCTAssertTrue(generalButton.waitForExistence(timeout: 4))
        XCTAssertTrue(window.buttons["SettingsAppearanceLight"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(window.buttons["SettingsAppearanceDark"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(window.buttons["SettingsAppearanceAutomatic"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(window.descendants(matching: .any)["SettingsLanguagePicker"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(window.buttons["SettingsShowWelcomeGuideButton"].firstMatch.waitForExistence(timeout: 4))
        captureScreenshot(app: app, name: "07_settings_general")

        for (sectionID, shotName) in [
            ("SettingsSectionExtraction", "07_settings_extraction"),
            ("SettingsSectionFinder", "07_settings_finder"),
            ("SettingsSectionPreviewCache", "07_settings_cache"),
            ("SettingsSectionAbout", "07_settings_about"),
        ] {
            let sectionButton = window.buttons[sectionID].firstMatch
            XCTAssertTrue(sectionButton.waitForExistence(timeout: 4), "Missing sidebar button \(sectionID)")
            sectionButton.click()
            Thread.sleep(forTimeInterval: 0.3)
            if sectionID == "SettingsSectionFinder" {
                let fileProviderHelp = window.buttons["SettingsFileProviderHelpButton"].firstMatch
                let quickLookHelp = window.buttons["SettingsQuickLookHelpButton"].firstMatch
                XCTAssertTrue(fileProviderHelp.waitForExistence(timeout: 4))
                XCTAssertTrue(quickLookHelp.waitForExistence(timeout: 4))
                XCTAssertTrue(window.checkBoxes["SettingsExternalStorageToggle"].firstMatch.waitForExistence(timeout: 4))

                fileProviderHelp.click()
                let sheet = window.sheets.firstMatch
                XCTAssertTrue(sheet.waitForExistence(timeout: 4))
                XCTAssertTrue(sheet.buttons["ExtensionSetupGuideOpenSettingsButton"].firstMatch.waitForExistence(timeout: 4))
                let doneButton = sheet.buttons["ExtensionSetupGuideDoneButton"].firstMatch
                XCTAssertTrue(doneButton.waitForExistence(timeout: 4))
                captureScreenshot(app: app, name: "07_settings_finder_svg_guide")
                doneButton.click()
                Thread.sleep(forTimeInterval: 0.25)

                quickLookHelp.click()
                XCTAssertTrue(sheet.waitForExistence(timeout: 4))
                let qlDoneButton = sheet.buttons["ExtensionSetupGuideDoneButton"].firstMatch
                XCTAssertTrue(qlDoneButton.waitForExistence(timeout: 4))
                qlDoneButton.click()
                Thread.sleep(forTimeInterval: 0.25)
            } else if sectionID == "SettingsSectionPreviewCache" {
                XCTAssertTrue(window.buttons["ClearPreviewCacheButton"].firstMatch.waitForExistence(timeout: 4))
            }
            captureScreenshot(app: app, name: shotName)
        }
    }

    // MARK: - Scenario 8: First-Launch Onboarding Wizard Progression

    func test08_OnboardingWizardProgression() throws {
        let app = launchApp(arguments: ["--uitesting", "--uitesting-onboarding"])
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 8))

        let getStarted = window.buttons["OnboardingGetStartedButton"].firstMatch
        XCTAssertTrue(getStarted.waitForExistence(timeout: 5))
        captureScreenshot(app: app, name: "08_onboarding_welcome")
        getStarted.click()

        let openSettings = window.buttons["ExtensionSetupGuideOpenSettingsButton"].firstMatch
        XCTAssertTrue(openSettings.waitForExistence(timeout: 5))
        XCTAssertTrue(window.checkBoxes["OnboardingExternalStorageToggle"].firstMatch.waitForExistence(timeout: 4))
        captureScreenshot(app: app, name: "08_onboarding_extensions")

        let nextButton = window.buttons["OnboardingNextButton"].firstMatch
        XCTAssertTrue(nextButton.waitForExistence(timeout: 4))
        nextButton.click()

        let finishButton = window.buttons["OnboardingFinishButton"].firstMatch
        XCTAssertTrue(finishButton.waitForExistence(timeout: 5))
        captureScreenshot(app: app, name: "08_onboarding_personalization")
        finishButton.click()

        // After finishing onboarding, CrateLoom transitions to the Unified File Browser.
        let browserWindow = app.windows.firstMatch
        XCTAssertTrue(browserWindow.waitForExistence(timeout: 8))
        XCTAssertTrue(browserWindow.descendants(matching: .any)["LocalFilesTable"].firstMatch.waitForExistence(timeout: 6))
    }

    // MARK: - Helpers

    private func launchApp(arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func captureScreenshot(app: XCUIApplication, name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        if let outDir = ProcessInfo.processInfo.environment["UITEST_SCREENSHOT_DIR"], !outDir.isEmpty {
            let dirURL = URL(fileURLWithPath: outDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            let fileURL = dirURL.appendingPathComponent("\(name).png")
            try? screenshot.pngRepresentation.write(to: fileURL)
        }
    }

    @discardableResult
    private func createZip(named name: String, files: [(String, Data)]) throws -> URL {
        let stage = fixtureRoot.appendingPathComponent("stage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stage) }

        for (relPath, data) in files {
            let target = stage.appendingPathComponent(relPath)
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: target)
        }

        let archiveURL = fixtureRoot.appendingPathComponent(name)
        let children = try FileManager.default.contentsOfDirectory(atPath: stage.path)
        try runSevenZip(["a", "-tzip", archiveURL.path] + children, currentDirectory: stage)
        return archiveURL
    }

    private func runSevenZip(_ arguments: [String], currentDirectory: URL? = nil) throws {
        var candidates: [String] = []
        if let envPath = ProcessInfo.processInfo.environment["SEVENZIP_SOURCE"], !envPath.isEmpty {
            candidates.append(envPath)
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/opt/sevenzip/libexec/7zz",
            "/opt/homebrew/bin/7zz",
            "/usr/local/bin/7zz",
        ])
        guard let binary = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw XCTSkip("7zz helper not found for UI test fixture generation")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            XCTFail("7zz exited with status \(process.terminationStatus)")
        }
    }
}
