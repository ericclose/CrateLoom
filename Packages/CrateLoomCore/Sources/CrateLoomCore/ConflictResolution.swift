import Foundation

public enum ConflictAction: String, Sendable, Equatable {
    case replace
    case overwriteIfNewer
    case keepBoth
    case skip
}

public struct ConflictDecision: Sendable, Equatable {
    public let action: ConflictAction
    public let applyToAll: Bool

    public init(action: ConflictAction, applyToAll: Bool = false) {
        self.action = action
        self.applyToAll = applyToAll
    }
}

public struct FileConflict: Sendable, Equatable, Identifiable {
    public var id: String { destinationPath }
    public let name: String
    public let destinationPath: String
    public let isDirectory: Bool
    public let existingSize: UInt64?
    public let existingModifiedDate: Date?
    public let incomingSize: UInt64?
    public let incomingModifiedDate: Date?

    public init(
        name: String,
        destinationPath: String,
        isDirectory: Bool,
        existingSize: UInt64? = nil,
        existingModifiedDate: Date? = nil,
        incomingSize: UInt64? = nil,
        incomingModifiedDate: Date? = nil
    ) {
        self.name = name
        self.destinationPath = destinationPath
        self.isDirectory = isDirectory
        self.existingSize = existingSize
        self.existingModifiedDate = existingModifiedDate
        self.incomingSize = incomingSize
        self.incomingModifiedDate = incomingModifiedDate
    }

    /// Returns `true` when the incoming item's modification date is strictly newer than the existing item's.
    public var isIncomingNewer: Bool {
        guard let incoming = incomingModifiedDate, let existing = existingModifiedDate else {
            return false
        }
        return incoming > existing
    }
}

public typealias ConflictHandler = @Sendable (FileConflict) async -> ConflictDecision

public enum ConflictNameGenerator {
    public static func uniqueURL(for targetURL: URL) -> URL {
        let fm = FileManager.default
        if !fm.fileExists(atPath: targetURL.path) {
            return targetURL
        }

        let directory = targetURL.deletingLastPathComponent()
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: targetURL.path, isDirectory: &isDir)
        let treatAsDirectory = (exists && isDir.boolValue) || targetURL.hasDirectoryPath

        let ext = treatAsDirectory ? "" : targetURL.pathExtension
        let stem = treatAsDirectory
            ? targetURL.lastPathComponent
            : (ext.isEmpty ? targetURL.lastPathComponent : targetURL.deletingPathExtension().lastPathComponent)

        var counter = 2
        while true {
            let candidateName = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            let candidateURL = directory.appendingPathComponent(candidateName)
            if !fm.fileExists(atPath: candidateURL.path) {
                return candidateURL
            }
            counter += 1
        }
    }
}

public actor ConflictResolver {
    private var stickyAction: ConflictAction?
    private let handler: ConflictHandler?

    public init(handler: ConflictHandler?) {
        self.handler = handler
    }

    public func resolve(_ conflict: FileConflict) async -> ConflictAction {
        if let stickyAction {
            return stickyAction
        }

        guard let handler else {
            return .keepBoth
        }

        let decision = await handler(conflict)
        if decision.applyToAll {
            stickyAction = decision.action
        }
        return decision.action
    }
}
