import AppKit
import CrateLoomCore
import FinderSync

final class FinderSync: FIFinderSync {
    private let externalStoragePreferences = FinderExternalStoragePreferenceStore.sharedForExtension()

    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems || menuKind == .contextualMenuForContainer else {
            return nil
        }
        let urls = selectedTargetURLs()
        guard FinderExternalStoragePolicy.shouldShowContextMenu(
            for: urls,
            allowExternalStorage: externalStoragePreferences.isEnabled
        ) else {
            return nil
        }

        let rootMenu = NSMenu(title: "")
        let parentItem = NSMenuItem(title: "CrateLoom", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "CrateLoom")

        if FinderHandoff.areAllSupportedArchives(urls) {
            if urls.count == 1 {
                let openItem = NSMenuItem(
                    title: String(localized: "Open with CrateLoom"),
                    action: #selector(openSelected(_:)),
                    keyEquivalent: ""
                )
                openItem.target = self
                submenu.addItem(openItem)
            }

            let extractHereItem = NSMenuItem(
                title: String(localized: "Extract Here"),
                action: #selector(extractHereSelected(_:)),
                keyEquivalent: ""
            )
            extractHereItem.target = self
            submenu.addItem(extractHereItem)

            let extractToFolderTitle: String
            if urls.count == 1, let only = urls.first {
                let folderName = Self.abbreviatedFilename(
                    ArchiveFormat.stripArchiveExtension(from: only.lastPathComponent)
                )
                extractToFolderTitle = String(localized: "Extract to \"\(folderName)/\"")
            } else {
                extractToFolderTitle = String(localized: "Extract to Separate Folders")
            }
            let extractToFolderItem = NSMenuItem(
                title: extractToFolderTitle,
                action: #selector(extractToFolderSelected(_:)),
                keyEquivalent: ""
            )
            extractToFolderItem.target = self
            submenu.addItem(extractToFolderItem)

            let extractToItem = NSMenuItem(
                title: String(localized: "Extract to…"),
                action: #selector(extractToSelected(_:)),
                keyEquivalent: ""
            )
            extractToItem.target = self
            submenu.addItem(extractToItem)

            let testItem = NSMenuItem(
                title: String(localized: "Test Archive"),
                action: #selector(testArchivesSelected(_:)),
                keyEquivalent: ""
            )
            testItem.target = self
            submenu.addItem(testItem)

            submenu.addItem(.separator())
        }

        let zipLabel = Self.abbreviatedFilename(
            CompressionRequest.suggestedArchiveFilename(for: urls, format: .zip)
        )
        let quickZipItem = NSMenuItem(
            title: String(localized: "Compress to \"\(zipLabel)\""),
            action: #selector(quickCompressZipSelected(_:)),
            keyEquivalent: ""
        )
        quickZipItem.target = self
        submenu.addItem(quickZipItem)

        let sevenZipLabel = Self.abbreviatedFilename(
            CompressionRequest.suggestedArchiveFilename(for: urls, format: .sevenZip)
        )
        let quickSevenZipItem = NSMenuItem(
            title: String(localized: "Compress to \"\(sevenZipLabel)\""),
            action: #selector(quickCompressSevenZipSelected(_:)),
            keyEquivalent: ""
        )
        quickSevenZipItem.target = self
        submenu.addItem(quickSevenZipItem)

        let compressItem = NSMenuItem(
            title: String(localized: "Compress with Options…"),
            action: #selector(compressSelected(_:)),
            keyEquivalent: ""
        )
        compressItem.target = self
        submenu.addItem(compressItem)

        parentItem.submenu = submenu
        rootMenu.addItem(parentItem)

        let checksumParent = NSMenuItem(title: String(localized: "Checksum"), action: nil, keyEquivalent: "")
        let checksumMenu = NSMenu(title: String(localized: "Checksum"))
        let checksumItems: [(ChecksumAlgorithm, Selector)] = [
            (.sha256, #selector(checksumSHA256Selected(_:))),
            (.sha1, #selector(checksumSHA1Selected(_:))),
            (.crc32, #selector(checksumCRC32Selected(_:))),
            (.all, #selector(checksumAllSelected(_:))),
        ]
        for (algorithm, selector) in checksumItems {
            let title = algorithm == .all ? String(localized: "All") : algorithm.displayName
            let algItem = NSMenuItem(
                title: title,
                action: selector,
                keyEquivalent: ""
            )
            algItem.target = self
            checksumMenu.addItem(algItem)
        }
        checksumParent.submenu = checksumMenu
        rootMenu.addItem(checksumParent)
        return rootMenu
    }

    @objc private func openSelected(_ sender: AnyObject?) {
        openHandoff { urls in
            guard let first = urls.first else {
                throw ArchiveEngineError.emptySources
            }
            return try FinderHandoff.makeOpenURL(for: first)
        }
    }

    @objc private func compressSelected(_ sender: AnyObject?) {
        openHandoff { try FinderHandoff.makeCompressURL(for: $0) }
    }

    @objc private func quickCompressZipSelected(_ sender: AnyObject?) {
        openHandoff { try FinderHandoff.makeQuickCompressURL(for: $0, format: .zip) }
    }

    @objc private func quickCompressSevenZipSelected(_ sender: AnyObject?) {
        openHandoff { try FinderHandoff.makeQuickCompressURL(for: $0, format: .sevenZip) }
    }

    @objc private func extractHereSelected(_ sender: AnyObject?) {
        openHandoff { try FinderHandoff.makeExtractHereURL(for: $0) }
    }

    @objc private func extractToFolderSelected(_ sender: AnyObject?) {
        openHandoff { try FinderHandoff.makeExtractToFolderURL(for: $0) }
    }

    @objc private func extractToSelected(_ sender: AnyObject?) {
        openHandoff { try FinderHandoff.makeExtractToURL(for: $0) }
    }

    @objc private func testArchivesSelected(_ sender: AnyObject?) {
        openHandoff { try FinderHandoff.makeTestURL(for: $0) }
    }

    @objc private func checksumSHA256Selected(_ sender: AnyObject?) {
        openHandoff { try FinderHandoff.makeChecksumURL(for: $0, algorithm: .sha256) }
    }

    @objc private func checksumSHA1Selected(_ sender: AnyObject?) {
        openHandoff { try FinderHandoff.makeChecksumURL(for: $0, algorithm: .sha1) }
    }

    @objc private func checksumCRC32Selected(_ sender: AnyObject?) {
        openHandoff { try FinderHandoff.makeChecksumURL(for: $0, algorithm: .crc32) }
    }

    @objc private func checksumAllSelected(_ sender: AnyObject?) {
        openHandoff { try FinderHandoff.makeChecksumURL(for: $0, algorithm: .all) }
    }

    private func openHandoff(_ buildURL: ([URL]) throws -> URL) {
        let urls = selectedTargetURLs()
        guard let handoffURL = try? buildURL(urls) else {
            return
        }
        NSWorkspace.shared.open(handoffURL)
    }

    private func selectedTargetURLs() -> [URL] {
        let controller = FIFinderSyncController.default()
        if let selected = controller.selectedItemURLs(), !selected.isEmpty {
            return selected
        }
        if let targeted = controller.targetedURL() {
            return [targeted]
        }
        return []
    }

    private static func abbreviatedFilename(_ filename: String, maxLength: Int = 36) -> String {
        guard filename.count > maxLength else { return filename }
        let prefixCount = (maxLength - 1) / 2
        let suffixCount = maxLength - 1 - prefixCount
        return "\(filename.prefix(prefixCount))…\(filename.suffix(suffixCount))"
    }
}
