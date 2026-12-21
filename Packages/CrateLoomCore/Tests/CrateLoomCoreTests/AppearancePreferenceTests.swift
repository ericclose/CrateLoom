import Foundation
import XCTest
@testable import CrateLoomCore

final class AppearancePreferenceTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "CrateLoomCoreTests.AppearancePreference.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testDefaultsToAutomaticWhenUnset() {
        let store = AppAppearanceStore(defaults: defaults)
        XCTAssertEqual(store.mode, .automatic)
    }

    func testPersistsLightDarkAndAutomaticModesAcrossInstances() {
        let writer = AppAppearanceStore(defaults: defaults)

        writer.mode = .dark
        XCTAssertEqual(AppAppearanceStore(defaults: defaults).mode, .dark)

        writer.mode = .light
        XCTAssertEqual(AppAppearanceStore(defaults: defaults).mode, .light)

        writer.mode = .automatic
        XCTAssertEqual(AppAppearanceStore(defaults: defaults).mode, .automatic)
    }

    func testFallsBackToAutomaticForUnknownStoredValue() {
        defaults.set("sepia", forKey: AppAppearanceStore.storageKey)
        let store = AppAppearanceStore(defaults: defaults)
        XCTAssertEqual(store.mode, .automatic)
    }
}
