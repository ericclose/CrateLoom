import Foundation
import Testing
@testable import CrateLoomCore

@Suite("SystemExtensionsSupport")
struct SystemExtensionsSupportTests {
    // MARK: - SystemSettingsExtensionsRouter

    @Test("macOS 15+ candidate URLs prioritize Login Items & Extensions -> Extensions before legacy fallback")
    func candidateURLsOrderingMacOS15AndLater() {
        let urls = SystemSettingsExtensionsRouter.candidateURLs(macOSMajorVersion: 15)
        #expect(urls.count == 3)
        #expect(urls[0].absoluteString == "x-apple.systempreferences:com.apple.LoginItems-Settings.extension?ExtensionItems")
        #expect(urls[1].absoluteString == "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
        #expect(urls[2].absoluteString == "x-apple.systempreferences:com.apple.ExtensionsPreferences")

        let macOS26URLs = SystemSettingsExtensionsRouter.candidateURLs(macOSMajorVersion: 26)
        #expect(macOS26URLs == urls)
    }

    @Test("macOS 14 candidate URLs prioritize legacy ExtensionsPreferences pane first")
    func candidateURLsOrderingMacOS14() {
        let urls = SystemSettingsExtensionsRouter.candidateURLs(macOSMajorVersion: 14)
        #expect(urls.count == 3)
        #expect(urls[0].absoluteString == "x-apple.systempreferences:com.apple.ExtensionsPreferences")
        #expect(urls[1].absoluteString == "x-apple.systempreferences:com.apple.LoginItems-Settings.extension?ExtensionItems")
        #expect(urls[2].absoluteString == "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
    }

    @Test("Router opens first candidate URL and skips fallback")
    func opensPrimaryURLFirst() {
        let candidates = SystemSettingsExtensionsRouter.candidateURLs(macOSMajorVersion: 15)
        var attempted: [URL] = []
        var fallbackCalled = false

        let result = SystemSettingsExtensionsRouter.open(
            candidates: candidates,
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
        let candidates = SystemSettingsExtensionsRouter.candidateURLs(macOSMajorVersion: 15)
        var attempted: [URL] = []
        var fallbackCalled = false

        let result = SystemSettingsExtensionsRouter.open(
            candidates: candidates,
            using: { url in
                attempted.append(url)
                return url == SystemSettingsExtensionsRouter.legacyExtensionsURL
            },
            fallback: {
                fallbackCalled = true
            }
        )

        #expect(result == .openedURL(SystemSettingsExtensionsRouter.legacyExtensionsURL))
        #expect(attempted == candidates)
        #expect(!fallbackCalled)
    }

    @Test("Router invokes fallback when every deep-link URL fails to open")
    func invokesFallbackWhenAllURLsFail() {
        let candidates = SystemSettingsExtensionsRouter.candidateURLs(macOSMajorVersion: 15)
        var attempted: [URL] = []
        var fallbackCalled = false

        let result = SystemSettingsExtensionsRouter.open(
            candidates: candidates,
            using: { url in
                attempted.append(url)
                return false
            },
            fallback: {
                fallbackCalled = true
            }
        )

        #expect(result == .usedFallback)
        #expect(attempted == candidates)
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

        let unknownOutput = "?    com.crateloom.app.quicklook(0.1.0)\tUUID\t2026-12-21\t/Applications/CrateLoom.app/Contents/PlugIns/CrateLoomQuickLook.appex\n"
        #expect(PlugInKitStatusParser.parseStatus(from: unknownOutput, bundleIdentifier: id, defaultElectionIsEnabled: true) == .unknown)
        #expect(!ExtensionActivationStatus.checking.isEnabled)
        #expect(!ExtensionActivationStatus.unknown.isEnabled)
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
}
