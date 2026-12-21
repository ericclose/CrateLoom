import Foundation
import Testing
@testable import CrateLoomCore

@Suite("FinderExternalStoragePreference")
struct FinderExternalStoragePreferenceTests {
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
