import AppKit
import SwiftUI

private struct OpenArchiveActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

private extension FocusedValues {
    var openArchiveAction: (() -> Void)? {
        get { self[OpenArchiveActionKey.self] }
        set { self[OpenArchiveActionKey.self] = newValue }
    }
}

private struct ArchiveBrowserWindow: View {
    @State private var viewModel = ArchiveBrowserViewModel()

    var body: some View {
        ArchiveBrowserView(viewModel: viewModel)
            .focusedSceneValue(\.openArchiveAction) {
                viewModel.presentOpenPanel()
            }
            .onOpenURL { url in
                Task {
                    await viewModel.openArchive(at: url)
                }
            }
    }
}

@main
struct CrateLoomApp: App {
    @FocusedValue(\.openArchiveAction) private var openArchiveAction

    var body: some Scene {
        WindowGroup {
            ArchiveBrowserWindow()
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Archive…") {
                    openArchiveAction?()
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(openArchiveAction == nil)
            }
        }
    }
}
