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
        guard !selectedTargetURLs().isEmpty else {
            return nil
        }

        let menu = NSMenu(title: "")
        let item = NSMenuItem(
            title: "Compress with CrateLoom…",
            action: #selector(compressSelected(_:)),
            keyEquivalent: ""
        )
        item.target = self
        menu.addItem(item)
        return menu
    }

    @objc private func compressSelected(_ sender: AnyObject?) {
        let urls = selectedTargetURLs()
        guard let handoffURL = try? FinderHandoff.makeCompressURL(for: urls) else {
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
}
