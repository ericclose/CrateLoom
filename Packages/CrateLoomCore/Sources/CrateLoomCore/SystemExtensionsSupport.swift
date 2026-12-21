import Foundation

/// Activation state of a bundled macOS App Extension (Finder Sync / File Provider or Quick Look).
public enum ExtensionActivationStatus: String, Sendable, Equatable {
    case checking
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

/// Resolves and opens macOS System Settings' Extensions view so users can reach both
/// File Provider (Finder Sync) and Quick Look toggles in one flow.
public enum SystemSettingsExtensionsRouter {
    /// macOS 15+ Login Items & Extensions -> Extensions anchor.
    public static let primaryExtensionsURL = URL(
        string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension?ExtensionItems"
    )!

    /// macOS 15+ Login Items & Extensions root pane.
    public static let loginItemsSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
    )!

    /// macOS 14 Extensions preference pane (also kept as fallback on macOS 15+).
    public static let legacyExtensionsURL = URL(
        string: "x-apple.systempreferences:com.apple.ExtensionsPreferences"
    )!

    /// Ordered candidate URLs tailored to the host macOS major version.
    ///
    /// On macOS 15+, Login Items & Extensions -> Extensions is tried first.
    /// On macOS 14, `com.apple.ExtensionsPreferences` is tried first because `NSWorkspace.open`
    /// returns `true` for any `x-apple.systempreferences:` URL even when the macOS 15 pane does not exist.
    public static func candidateURLs(
        macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> [URL] {
        if macOSMajorVersion >= 15 {
            return [
                primaryExtensionsURL,
                loginItemsSettingsURL,
                legacyExtensionsURL,
            ]
        }
        return [
            legacyExtensionsURL,
            primaryExtensionsURL,
            loginItemsSettingsURL,
        ]
    }

    /// Attempts to open each candidate URL in order, invoking `fallback` only if none succeed.
    @discardableResult
    public static func open(
        candidates: [URL] = candidateURLs(),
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

/// Deep monitor in `CrateLoomCore` owning dual-extension status transitions
/// (`unknown → checking → resolved`), overlapping refresh cancellation, and `pluginkit` parsing
/// behind two narrow injectable probe adapters.
@MainActor
public final class SystemExtensionsMonitor {
    public private(set) var snapshot: SystemExtensionsSnapshot
    public var onSnapshotChange: (@MainActor (SystemExtensionsSnapshot) -> Void)?

    private let isFileProviderEnabled: @Sendable () -> Bool
    private let queryQuickLookOutput: @Sendable (String) async -> String?
    private let quickLookBundleIdentifier: String
    private var refreshTask: Task<Void, Never>?

    public init(
        isFileProviderEnabled: @escaping @Sendable () -> Bool,
        queryQuickLookOutput: @escaping @Sendable (String) async -> String?,
        quickLookBundleIdentifier: String = PlugInKitStatusParser.quickLookExtensionIdentifier
    ) {
        self.isFileProviderEnabled = isFileProviderEnabled
        self.queryQuickLookOutput = queryQuickLookOutput
        self.quickLookBundleIdentifier = quickLookBundleIdentifier
        self.snapshot = SystemExtensionsSnapshot(
            fileProvider: isFileProviderEnabled() ? .enabled : .disabled,
            quickLook: .checking
        )
    }

    @discardableResult
    public func refresh() -> Task<Void, Never> {
        let fileProviderStatus: ExtensionActivationStatus = isFileProviderEnabled() ? .enabled : .disabled
        let quickLookStatus: ExtensionActivationStatus = snapshot.quickLook == .unknown
            ? .checking
            : snapshot.quickLook
        updateSnapshot(SystemExtensionsSnapshot(fileProvider: fileProviderStatus, quickLook: quickLookStatus))

        refreshTask?.cancel()
        let query = queryQuickLookOutput
        let bundleIdentifier = quickLookBundleIdentifier
        let task = Task { [weak self] in
            let output = await query(bundleIdentifier)
            guard let self, !Task.isCancelled else { return }
            let resolvedQuickLook: ExtensionActivationStatus
            if let output {
                resolvedQuickLook = PlugInKitStatusParser.parseStatus(
                    from: output,
                    bundleIdentifier: bundleIdentifier,
                    defaultElectionIsEnabled: true
                )
            } else {
                resolvedQuickLook = .unknown
            }
            self.updateSnapshot(
                SystemExtensionsSnapshot(
                    fileProvider: self.snapshot.fileProvider,
                    quickLook: resolvedQuickLook
                )
            )
        }
        refreshTask = task
        return task
    }

    public func cancelPendingRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    private func updateSnapshot(_ updated: SystemExtensionsSnapshot) {
        guard updated != snapshot else { return }
        snapshot = updated
        onSnapshotChange?(updated)
    }
}
