import Foundation
import XCTest
@testable import CrateLoomCore

final class BrowserViewModeTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "CrateLoomCoreTests.BrowserViewMode.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testDefaultsToListWhenUnset() {
        let store = BrowserViewModeStore(defaults: defaults)
        XCTAssertEqual(store.mode, .list)
    }

    func testPersistsIconsAndListModesAcrossInstances() {
        let writer = BrowserViewModeStore(defaults: defaults)

        writer.mode = .icons
        XCTAssertEqual(BrowserViewModeStore(defaults: defaults).mode, .icons)

        writer.mode = .list
        XCTAssertEqual(BrowserViewModeStore(defaults: defaults).mode, .list)
    }

    func testFallsBackToListForUnknownStoredValue() {
        defaults.set("columns", forKey: BrowserViewModeStore.storageKey)
        let store = BrowserViewModeStore(defaults: defaults)
        XCTAssertEqual(store.mode, .list)
    }
}
