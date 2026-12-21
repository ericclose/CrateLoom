import Foundation

/// Volume attributes used to decide whether a file resides on external or removable storage.
public struct VolumeCharacteristics: Sendable, Equatable {
    public let isRemovable: Bool?
    public let isEjectable: Bool?
    public let isInternal: Bool?
    public let isLocal: Bool?

    public init(
        isRemovable: Bool? = nil,
        isEjectable: Bool? = nil,
        isInternal: Bool? = nil,
        isLocal: Bool? = nil
    ) {
        self.isRemovable = isRemovable
        self.isEjectable = isEjectable
        self.isInternal = isInternal
        self.isLocal = isLocal
    }

    /// Returns `true` when the volume is removable, ejectable, non-internal (e.g. external SSD), or remote/network.
    public var isExternalStorage: Bool {
        if isRemovable == true || isEjectable == true {
            return true
        }
        if isInternal == false || isLocal == false {
            return true
        }
        return false
    }
}

/// Evaluates whether the Finder Sync context menu should appear for selected URLs given the external-storage setting.
public enum FinderExternalStoragePolicy {
    public static func characteristics(for url: URL) -> VolumeCharacteristics {
        let keys: Set<URLResourceKey> = [
            .volumeIsRemovableKey,
            .volumeIsEjectableKey,
            .volumeIsInternalKey,
            .volumeIsLocalKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else {
            return VolumeCharacteristics()
        }
        return VolumeCharacteristics(
            isRemovable: values.volumeIsRemovable,
            isEjectable: values.volumeIsEjectable,
            isInternal: values.volumeIsInternal,
            isLocal: values.volumeIsLocal
        )
    }

    public static func shouldShowContextMenu(
        for urls: [URL],
        allowExternalStorage: Bool,
        volumeClassifier: (URL) -> VolumeCharacteristics = characteristics(for:)
    ) -> Bool {
        guard !urls.isEmpty else { return false }
        if allowExternalStorage {
            return true
        }
        return !urls.contains { volumeClassifier($0).isExternalStorage }
    }
}

/// Persists whether Finder Sync context menus are shown on external and removable storage volumes.
public final class FinderExternalStoragePreferenceStore: @unchecked Sendable {
    public static let storageKey = "finderContextMenusOnExternalStorage"
    public static let hostAppSuiteName = "com.crateloom.app"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Creates a store reading the host app's preference domain from the sandboxed Finder Sync extension.
    public static func sharedForExtension() -> FinderExternalStoragePreferenceStore {
        FinderExternalStoragePreferenceStore(
            defaults: UserDefaults(suiteName: hostAppSuiteName) ?? .standard
        )
    }

    public var isEnabled: Bool {
        get {
            defaults.object(forKey: Self.storageKey) as? Bool ?? true
        }
        set {
            defaults.set(newValue, forKey: Self.storageKey)
        }
    }
}
