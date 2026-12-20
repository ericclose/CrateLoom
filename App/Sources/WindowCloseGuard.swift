import AppKit
import SwiftUI

struct WindowCloseGuard: NSViewRepresentable {
    let isDocumentEdited: Bool
    let hasUnappliedEdits: () -> Bool
    let onUpdateAndClose: () async -> Bool
    let onDiscard: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            hasUnappliedEdits: hasUnappliedEdits,
            onUpdateAndClose: onUpdateAndClose,
            onDiscard: onDiscard
        )
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let edited = isDocumentEdited
        DispatchQueue.main.async {
            if let window = view.window {
                context.coordinator.attach(to: window)
                window.isDocumentEdited = edited
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hasUnappliedEdits = hasUnappliedEdits
        context.coordinator.onUpdateAndClose = onUpdateAndClose
        context.coordinator.onDiscard = onDiscard
        if let window = nsView.window {
            context.coordinator.attach(to: window)
            if window.isDocumentEdited != isDocumentEdited {
                window.isDocumentEdited = isDocumentEdited
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate {
        var hasUnappliedEdits: () -> Bool
        var onUpdateAndClose: () async -> Bool
        var onDiscard: () -> Void
        private weak var attachedWindow: NSWindow?
        private var bypassWarningOnce = false

        init(
            hasUnappliedEdits: @escaping () -> Bool,
            onUpdateAndClose: @escaping () async -> Bool,
            onDiscard: @escaping () -> Void
        ) {
            self.hasUnappliedEdits = hasUnappliedEdits
            self.onUpdateAndClose = onUpdateAndClose
            self.onDiscard = onDiscard
        }

        func attach(to window: NSWindow) {
            guard attachedWindow !== window else { return }
            attachedWindow = window
            window.delegate = self
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            if bypassWarningOnce {
                bypassWarningOnce = false
                return true
            }
            guard hasUnappliedEdits() else {
                return true
            }

            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Unapplied Edits in Edit Workspace")
            alert.informativeText = String(localized: "One or more files opened in external apps have changes that have not been written back to the Archive.")
            alert.addButton(withTitle: String(localized: "Update Archive & Close"))
            alert.addButton(withTitle: String(localized: "Discard & Close"))
            alert.addButton(withTitle: String(localized: "Cancel"))

            let response = alert.runModal()
            switch response {
            case .alertFirstButtonReturn:
                Task { @MainActor in
                    let succeeded = await self.onUpdateAndClose()
                    if succeeded {
                        self.bypassWarningOnce = true
                        sender.close()
                    }
                }
                return false
            case .alertSecondButtonReturn:
                onDiscard()
                return true
            default:
                return false
            }
        }
    }
}
