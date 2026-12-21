import Foundation
import Testing
@testable import CrateLoomCore

@Suite("SystemExtensionsSupport")
struct SystemExtensionsSupportTests {
    // MARK: - SystemSettingsExtensionsRouter

    @Test("Candidate URLs prioritize Login Items & Extensions -> Extensions before legacy fallback")
    func candidateURLsOrdering() {
        let urls = SystemSettingsExtensionsRouter.candidateURLs
        #expect(urls.count == 3)
        #expect(urls[0].absoluteString == "x-apple.systempreferences:com.apple.LoginItems-Settings.extension?ExtensionItems")
        #expect(urls[1].absoluteString == "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
        #expect(urls[2].absoluteString == "x-apple.systempreferences:com.apple.ExtensionsPreferences")
    }

    @Test("Router opens primary Extensions deep-link first and skips fallback")
    func opensPrimaryURLFirst() {
        var attempted: [URL] = []
        var fallbackCalled = false

        let result = SystemSettingsExtensionsRouter.open(
            using: { url in
                attempted.append(url)
                return true
            },
            fallback: {
                fallbackCalled = true
            }
        )

        #expect(result == .openedURL(SystemSettingsExtensionsRouter.primaryExtensionsURL))
        #expect(attempted == [SystemSettingsExtensionsRouter.primaryExtensionsURL])
        #expect(!fallbackCalled)
    }

    @Test("Router falls through failed URLs in order until one succeeds")
    func fallsThroughFailedURLs() {
        var attempted: [URL] = []
        var fallbackCalled = false

        let result = SystemSettingsExtensionsRouter.open(
            using: { url in
                attempted.append(url)
                return url == SystemSettingsExtensionsRouter.legacyExtensionsURL
            },
            fallback: {
                fallbackCalled = true
            }
        )

        #expect(result == .openedURL(SystemSettingsExtensionsRouter.legacyExtensionsURL))
        #expect(attempted == SystemSettingsExtensionsRouter.candidateURLs)
        #expect(!fallbackCalled)
    }

    @Test("Router invokes fallback when every deep-link URL fails to open")
    func invokesFallbackWhenAllURLsFail() {
        var attempted: [URL] = []
        var fallbackCalled = false

        let result = SystemSettingsExtensionsRouter.open(
            using: { url in
                attempted.append(url)
                return false
            },
            fallback: {
                fallbackCalled = true
            }
        )

        #expect(result == .usedFallback)
        #expect(attempted == SystemSettingsExtensionsRouter.candidateURLs)
        #expect(fallbackCalled)
    }

    // MARK: - PlugInKitStatusParser

    @Test("PlugInKit parser recognizes enabled, disabled, default, and missing Quick Look states")
    func plugInKitParserQuickLookStates() {
        let id = PlugInKitStatusParser.quickLookExtensionIdentifier

        let enabledOutput = "+    com.crateloom.app.quicklook(0.1.0)\tUUID\t2026-12-21\t/Applications/CrateLoom.app/Contents/PlugIns/CrateLoomQuickLook.appex\n"
        #expect(PlugInKitStatusParser.parseStatus(from: enabledOutput, bundleIdentifier: id, defaultElectionIsEnabled: true) == .enabled)

        let disabledOutput = "-    com.crateloom.app.quicklook(0.1.0)\tUUID\t2026-12-21\t/Applications/CrateLoom.app/Contents/PlugIns/CrateLoomQuickLook.appex\n"
        #expect(PlugInKitStatusParser.parseStatus(from: disabledOutput, bundleIdentifier: id, defaultElectionIsEnabled: true) == .disabled)

        let defaultOutput = "     com.crateloom.app.quicklook(0.1.0)\tUUID\t2026-12-21\t/Applications/CrateLoom.app/Contents/PlugIns/CrateLoomQuickLook.appex\n"
        #expect(PlugInKitStatusParser.parseStatus(from: defaultOutput, bundleIdentifier: id, defaultElectionIsEnabled: true) == .enabled)
        #expect(PlugInKitStatusParser.parseStatus(from: defaultOutput, bundleIdentifier: id, defaultElectionIsEnabled: false) == .disabled)

        let noMatchesOutput = "  (no matches)\n"
        #expect(PlugInKitStatusParser.parseStatus(from: noMatchesOutput, bundleIdentifier: id, defaultElectionIsEnabled: true) == .disabled)
    }

    @Test("PlugInKit parser ignores substring-colliding identifiers and superseded entries")
    func plugInKitParserBoundaryAndSuperseded() {
        let id = PlugInKitStatusParser.quickLookExtensionIdentifier
        let output = """
        +    com.crateloom.app.quicklook.other(1.0)
        =    com.crateloom.app.quicklook(0.0.9)
        -    com.crateloom.app.quicklook(0.1.0)
        """
        #expect(PlugInKitStatusParser.parseStatus(from: output, bundleIdentifier: id, defaultElectionIsEnabled: true) == .disabled)
    }

    // MARK: - FinderExternalStoragePreferenceStore & Policy

    @Test("External storage preference defaults to true and persists changes")
    func externalStoragePreferencePersistence() {
        let suiteName = "CrateLoomCoreTests.ExternalStorage.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = FinderExternalStoragePreferenceStore(defaults: defaults)
        #expect(store.isEnabled)

        store.isEnabled = false
        #expect(!FinderExternalStoragePreferenceStore(defaults: defaults).isEnabled)

        store.isEnabled = true
        #expect(FinderExternalStoragePreferenceStore(defaults: defaults).isEnabled)
    }

    @Test("External storage policy blocks external volumes only when disabled")
    func externalStoragePolicyEvaluation() {
        let internalURL = URL(fileURLWithPath: "/Users/test/Desktop/file.txt")
        let externalURL = URL(fileURLWithPath: "/Volumes/USBDrive/file.txt")

        let classifier: (URL) -> VolumeCharacteristics = { url in
            if url.path.hasPrefix("/Volumes/USBDrive") {
                return VolumeCharacteristics(isRemovable: true, isEjectable: true, isInternal: false, isLocal: true)
            }
            return VolumeCharacteristics(isRemovable: false, isEjectable: false, isInternal: true, isLocal: true)
        }

        #expect(FinderExternalStoragePolicy.shouldShowContextMenu(for: [], allowExternalStorage: true, volumeClassifier: classifier) == false)
        #expect(FinderExternalStoragePolicy.shouldShowContextMenu(for: [internalURL], allowExternalStorage: false, volumeClassifier: classifier) == true)
        #expect(FinderExternalStoragePolicy.shouldShowContextMenu(for: [externalURL], allowExternalStorage: true, volumeClassifier: classifier) == true)
        #expect(FinderExternalStoragePolicy.shouldShowContextMenu(for: [externalURL], allowExternalStorage: false, volumeClassifier: classifier) == false)
        #expect(FinderExternalStoragePolicy.shouldShowContextMenu(for: [internalURL, externalURL], allowExternalStorage: false, volumeClassifier: classifier) == false)
    }

    @Test("VolumeCharacteristics detects external SSDs and network volumes")
    func volumeCharacteristicsClassification() {
        #expect(!VolumeCharacteristics(isRemovable: false, isEjectable: false, isInternal: true, isLocal: true).isExternalStorage)
        #expect(VolumeCharacteristics(isRemovable: false, isEjectable: false, isInternal: false, isLocal: true).isExternalStorage)
        #expect(VolumeCharacteristics(isRemovable: false, isEjectable: false, isInternal: true, isLocal: false).isExternalStorage)
        #expect(VolumeCharacteristics(isRemovable: true, isEjectable: false, isInternal: true, isLocal: true).isExternalStorage)
        #expect(VolumeCharacteristics(isRemovable: false, isEjectable: true, isInternal: true, isLocal: true).isExternalStorage)
        #expect(!VolumeCharacteristics().isExternalStorage)
    }
}
