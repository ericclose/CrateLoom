import AppKit
import SwiftUI

@main
struct CrateLoomApp: App {
    @State private var viewModel = ArchiveBrowserViewModel()

    var body: some Scene {
        WindowGroup {
            ArchiveBrowserView(viewModel: viewModel)
                .onOpenURL { url in
                    Task {
                        await viewModel.openArchive(at: url)
                    }
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Archive…") {
                    viewModel.presentOpenPanel()
                }
                .keyboardShortcut("o", modifiers: .command)
            }
        }
    }
}
