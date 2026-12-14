import AppKit
import CrateLoomCore
import FinderSync

final class FinderSync: FIFinderSync {
    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems || menuKind == .contextualMenuForContainer else {
            return nil
        }
        let urls = selectedTargetURLs()
        guard !urls.isEmpty else {
            return nil
        }

        let rootMenu = NSMenu(title: "")
        let parentItem = NSMenuItem(title: "CrateLoom", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "CrateLoom")

        if FinderHandoff.areAllSupportedArchives(urls) {
            let extractHereItem = NSMenuItem(
                title: "Extract Here",
                action: #selector(extractHereSelected(_:)),
                keyEquivalent: ""
            )
            extractHereItem.target = self
            submenu.addItem(extractHereItem)

            let extractToItem = NSMenuItem(
                title: "Extract to…",
                action: #selector(extractToSelected(_:)),
                keyEquivalent: ""
            )
            extractToItem.target = self
            submenu.addItem(extractToItem)

            submenu.addItem(.separator())
        }

        let zipLabel = Self.abbreviatedFilename(
            CompressionRequest.suggestedArchiveFilename(for: urls, format: .zip)
        )
        let quickZipItem = NSMenuItem(
            title: "Compress to \"\(zipLabel)\"",
            action: #selector(quickCompressZipSelected(_:)),
            keyEquivalent: ""
        )
        quickZipItem.target = self
        submenu.addItem(quickZipItem)

        let sevenZipLabel = Self.abbreviatedFilename(
            CompressionRequest.suggestedArchiveFilename(for: urls, format: .sevenZip)
        )
        let quickSevenZipItem = NSMenuItem(
            title: "Compress to \"\(sevenZipLabel)\"",
            action: #selector(quickCompressSevenZipSelected(_:)),
            keyEquivalent: ""
        )
        quickSevenZipItem.target = self
        submenu.addItem(quickSevenZipItem)

        let compressItem = NSMenuItem(
            title: "Compress with Options…",
            action: #selector(compressSelected(_:)),
            keyEquivalent: ""
        )
        compressItem.target = self
        submenu.addItem(compressItem)

        parentItem.submenu = submenu
        rootMenu.addItem(parentItem)
        return rootMenu
    }

    @objc private func compressSelected(_ sender: AnyObject?) {
        let urls = selectedTargetURLs()
        guard let handoffURL = try? FinderHandoff.makeCompressURL(for: urls) else {
            return
        }
        NSWorkspace.shared.open(handoffURL)
    }

    @objc private func quickCompressZipSelected(_ sender: AnyObject?) {
        let urls = selectedTargetURLs()
        guard let handoffURL = try? FinderHandoff.makeQuickCompressURL(for: urls, format: .zip) else {
            return
        }
        NSWorkspace.shared.open(handoffURL)
    }

    @objc private func quickCompressSevenZipSelected(_ sender: AnyObject?) {
        let urls = selectedTargetURLs()
        guard let handoffURL = try? FinderHandoff.makeQuickCompressURL(for: urls, format: .sevenZip) else {
            return
        }
        NSWorkspace.shared.open(handoffURL)
    }

    @objc private func extractHereSelected(_ sender: AnyObject?) {
        let urls = selectedTargetURLs()
        guard let handoffURL = try? FinderHandoff.makeExtractHereURL(for: urls) else {
            return
        }
        NSWorkspace.shared.open(handoffURL)
    }

    @objc private func extractToSelected(_ sender: AnyObject?) {
        let urls = selectedTargetURLs()
        guard let handoffURL = try? FinderHandoff.makeExtractToURL(for: urls) else {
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
