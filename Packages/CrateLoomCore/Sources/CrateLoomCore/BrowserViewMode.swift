import Foundation

/// Presentation mode for the Unified File Browser content canvas.
public enum BrowserViewMode: String, Sendable, Equatable, CaseIterable, Identifiable {
    case icons
    case list

    public var id: String { rawValue }
}
