import AppKit
import CrateLoomCore
import Foundation

/// Applies and observes the persisted `AppAppearanceMode` across all application windows.
@MainActor
@Observable
final class AppAppearanceManager {
    static let shared = AppAppearanceManager()

    private let store: AppAppearanceStore
    private var defaultsObserver: NSObjectProtocol?

    private(set) var mode: AppAppearanceMode

    private init(store: AppAppearanceStore = AppAppearanceStore()) {
        self.store = store
        self.mode = store.mode
    }

    func startObserving() {
        apply(store.mode)
        guard defaultsObserver == nil else { return }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let storedMode = self.store.mode
                if storedMode != self.mode {
                    self.apply(storedMode)
                }
            }
        }
    }

    func setMode(_ newMode: AppAppearanceMode) {
        store.mode = newMode
        apply(newMode)
    }

    private func apply(_ newMode: AppAppearanceMode) {
        mode = newMode
        let targetAppearance: NSAppearance?
        switch newMode {
        case .automatic:
            targetAppearance = nil
        case .light:
            targetAppearance = NSAppearance(named: .aqua)
        case .dark:
            targetAppearance = NSAppearance(named: .darkAqua)
        }
        NSApplication.shared.appearance = targetAppearance
        for window in NSApplication.shared.windows {
            window.appearance = targetAppearance
        }
    }
}
