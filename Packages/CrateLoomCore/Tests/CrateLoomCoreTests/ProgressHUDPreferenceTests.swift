import Foundation
import XCTest
@testable import CrateLoomCore

final class ProgressHUDPreferenceTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "CrateLoomCoreTests.ProgressHUDPreference.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testDefaultsToKeepOnTopEnabledWhenUnset() {
        let store = ProgressHUDPreferenceStore(defaults: defaults)
        XCTAssertTrue(store.keepOnTop)
    }

    func testPersistsKeepOnTopChangesAcrossInstances() {
        let writer = ProgressHUDPreferenceStore(defaults: defaults)

        writer.keepOnTop = false
        XCTAssertFalse(ProgressHUDPreferenceStore(defaults: defaults).keepOnTop)

        writer.keepOnTop = true
        XCTAssertTrue(ProgressHUDPreferenceStore(defaults: defaults).keepOnTop)
    }
}
