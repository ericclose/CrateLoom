import Foundation

/// Activation state of a bundled macOS App Extension (Finder Sync / File Provider or Quick Look).
public enum ExtensionActivationStatus: String, Sendable, Equatable {
    case enabled
    case disabled
    case unknown

    public var isEnabled: Bool {
        self == .enabled
    }
}

/// Combined status snapshot for CrateLoom's bundled macOS extensions.
public struct SystemExtensionsSnapshot: Sendable, Equatable {
    public let fileProvider: ExtensionActivationStatus
    public let quickLook: ExtensionActivationStatus

    public init(
        fileProvider: ExtensionActivationStatus,
        quickLook: ExtensionActivationStatus
    ) {
        self.fileProvider = fileProvider
        self.quickLook = quickLook
    }

    public var areAllEnabled: Bool {
        fileProvider.isEnabled && quickLook.isEnabled
    }
}

/// Outcome of attempting to open macOS System Settings' Extensions view.
public enum SystemSettingsOpenResult: Sendable, Equatable {
    case openedURL(URL)
    case usedFallback
}

/// Resolves and opens macOS System Settings' Login Items & Extensions -> Extensions view
/// so users can reach both File Provider (Finder Sync) and Quick Look toggles under By App -> CrateLoom.
public enum SystemSettingsExtensionsRouter {
    /// macOS 15+ Login Items & Extensions -> Extensions anchor.
    public static let primaryExtensionsURL = URL(
        string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension?ExtensionItems"
    )!

    /// macOS 15+ Login Items & Extensions root pane.
    public static let loginItemsSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
    )!

    /// Legacy macOS Extensions preference pane fallback.
    public static let legacyExtensionsURL = URL(
        string: "x-apple.systempreferences:com.apple.ExtensionsPreferences"
    )!

    /// Ordered candidate URLs tried from most specific to broadest fallback.
    public static var candidateURLs: [URL] {
        [
            primaryExtensionsURL,
            loginItemsSettingsURL,
            legacyExtensionsURL,
        ]
    }

    /// Attempts to open each candidate URL in order, invoking `fallback` only if none succeed.
    @discardableResult
    public static func open(
        candidates: [URL] = candidateURLs,
        using openURL: (URL) -> Bool,
        fallback: () -> Void
    ) -> SystemSettingsOpenResult {
        for url in candidates {
            if openURL(url) {
                return .openedURL(url)
            }
        }
        fallback()
        return .usedFallback
    }
}

/// Parses `pluginkit -m -v -i <bundleID>` output into an `ExtensionActivationStatus`.
public enum PlugInKitStatusParser {
    public static let quickLookExtensionIdentifier = "com.crateloom.app.quicklook"
    public static let finderExtensionIdentifier = "com.crateloom.app.FinderExtension"

    /// Parses stdout from `pluginkit -m [-v] -i <bundleIdentifier>`.
    ///
    /// `pluginkit` prefixes each matching plug-in line with an election tag character:
    /// - `+` or `!`: user elected to enable (or debug-enable) the plug-in.
    /// - `-`: user elected to disable (ignore) the plug-in.
    /// - ` ` (space): default system election (enabled by default for Quick Look preview extensions;
    ///   opt-in / disabled by default for Finder Sync extensions).
    /// - `=`: superseded duplicate; ignored if an active line is present.
    /// - `?`: unknown user election state.
    public static func parseStatus(
        from output: String,
        bundleIdentifier: String,
        defaultElectionIsEnabled: Bool
    ) -> ExtensionActivationStatus {
        var resolved: ExtensionActivationStatus?

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard matchesBundleIdentifier(line: line, bundleIdentifier: bundleIdentifier),
                  let tag = line.first else {
                continue
            }

            switch tag {
            case "+", "!":
                return .enabled
            case "-":
                if resolved == nil {
                    resolved = .disabled
                }
            case " ":
                let candidate: ExtensionActivationStatus = defaultElectionIsEnabled ? .enabled : .disabled
                if candidate == .enabled {
                    resolved = .enabled
                } else if resolved == nil {
                    resolved = .disabled
                }
            case "?":
                if resolved == nil {
                    resolved = .unknown
                }
            case "=":
                continue
            default:
                continue
            }
        }

        return resolved ?? .disabled
    }

    private static func matchesBundleIdentifier(line: String, bundleIdentifier: String) -> Bool {
        guard !bundleIdentifier.isEmpty,
              let range = line.range(of: bundleIdentifier) else {
            return false
        }

        let beforeIsBoundary: Bool
        if range.lowerBound == line.startIndex {
            beforeIsBoundary = true
        } else {
            let prev = line[line.index(before: range.lowerBound)]
            beforeIsBoundary = prev.isWhitespace
        }

        let afterIsBoundary: Bool
        if range.upperBound == line.endIndex {
            afterIsBoundary = true
        } else {
            let next = line[range.upperBound]
            afterIsBoundary = next == "(" || next.isWhitespace
        }

        return beforeIsBoundary && afterIsBoundary
    }
}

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
