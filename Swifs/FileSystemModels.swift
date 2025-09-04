import Foundation

public enum FileType: Equatable, Codable, Sendable {
    case markdown
    case text
    case binary(extension: String)
    
    public var isTextBased: Bool {
        switch self {
        case .markdown, .text:
            return true
        case .binary:
            return false
        }
    }
}

public struct FileState: Equatable, Codable, Identifiable, Sendable {
    public let path: String
    public let checksum: String
    public let size: Int64
    public let modifiedAt: Date
    public let fileType: FileType
    public let exists: Bool
    
    public var id: String { path }
    
    public init(
        path: String,
        checksum: String,
        size: Int64,
        modifiedAt: Date,
        fileType: FileType,
        exists: Bool = true
    ) {
        self.path = path
        self.checksum = checksum
        self.size = size
        self.modifiedAt = modifiedAt
        self.fileType = fileType
        self.exists = exists
    }
}

public struct FolderState: Equatable, Codable, Identifiable, Sendable {
    public let path: String
    public let fileCount: Int
    public let totalSize: Int64
    public let lastModified: Date
    
    public var id: String { path }
    
    public init(path: String, fileCount: Int, totalSize: Int64, lastModified: Date) {
        self.path = path
        self.fileCount = fileCount
        self.totalSize = totalSize
        self.lastModified = lastModified
    }
}

public struct FileSystemState: Equatable, Sendable {
    public let rootPath: String
    public let files: [String: FileState]
    public let folders: [String: FolderState]
    public let version: Int
    public let timestamp: Date
    
    public init(
        rootPath: String,
        files: [String: FileState] = [:],
        folders: [String: FolderState] = [:],
        version: Int = 0,
        timestamp: Date = Date()
    ) {
        self.rootPath = rootPath
        self.files = files
        self.folders = folders
        self.version = version
        self.timestamp = timestamp
    }
    
    public func file(at path: String) -> FileState? {
        let normalizedPath = URL(fileURLWithPath: path).standardized.path
        return files[normalizedPath] ?? files.values.first { file in
            let fileNormalizedPath = URL(fileURLWithPath: file.path).standardized.path
            return fileNormalizedPath == normalizedPath || 
                   URL(fileURLWithPath: file.path).resolvingSymlinksInPath().path == URL(fileURLWithPath: normalizedPath).resolvingSymlinksInPath().path
        }
    }
    
    public func folder(at path: String) -> FolderState? {
        return folders[path]
    }
    
    public func files(in folder: String) -> [FileState] {
        let normalizedFolder = URL(fileURLWithPath: folder).standardized.path
        return files.values.filter { file in
            let parentPath = URL(fileURLWithPath: file.path).deletingLastPathComponent().standardized.path
            // Handle macOS /var vs /private/var normalization issues
            return parentPath == normalizedFolder || 
                   URL(fileURLWithPath: parentPath).resolvingSymlinksInPath().path == URL(fileURLWithPath: normalizedFolder).resolvingSymlinksInPath().path
        }
    }
    
    public func files(matching pattern: String) -> [FileState] {
        return files.values.filter { $0.path.contains(pattern) }
    }
    
    public func applying(_ update: StateUpdate) -> FileSystemState {
        var newFiles = files
        let newFolders = folders
        
        switch update {
        case .fileCreated(let file):
            newFiles[file.path] = file
            
        case .fileModified(let file):
            newFiles[file.path] = file
            
        case .fileDeleted(let path, _):
            newFiles.removeValue(forKey: path)
            
        case .fileMoved(let from, let to):
            newFiles.removeValue(forKey: from)
            newFiles[to.path] = to
            
        case .batchUpdate(let updates):
            var state = self
            for subUpdate in updates {
                state = state.applying(subUpdate)
            }
            return state
        }
        
        return FileSystemState(
            rootPath: rootPath,
            files: newFiles,
            folders: newFolders,
            version: version + 1,
            timestamp: Date()
        )
    }
}

public enum StateUpdate: Equatable, Sendable {
    case fileCreated(FileState)
    case fileModified(FileState)
    case fileDeleted(path: String, at: Date = Date())
    case fileMoved(from: String, to: FileState)
    case batchUpdate([StateUpdate])
    
    public var timestamp: Date {
        switch self {
        case .fileCreated(let file), .fileModified(let file):
            return file.modifiedAt
        case .fileMoved(_, let to):
            return to.modifiedAt
        case .fileDeleted(_, let date):
            return date
        case .batchUpdate:
            return Date()
        }
    }
    
    public var affectedPaths: Set<String> {
        switch self {
        case .fileCreated(let file), .fileModified(let file):
            return [file.path]
        case .fileDeleted(let path, _):
            return [path]
        case .fileMoved(let from, let to):
            return [from, to.path]
        case .batchUpdate(let updates):
            return updates.reduce(into: Set<String>()) { result, update in
                result.formUnion(update.affectedPaths)
            }
        }
    }
}

public enum FileSystemError: Error, LocalizedError, Equatable, Sendable {
    case fileNotFound(String)
    case permissionDenied(String)
    case checksumMismatch(expected: String, actual: String)
    case atomicWriteFailed(String)
    case invalidPath(String)
    case encodingError
    case watcherError(String)
    case conflictDetected(path: String)
    case directoryNotFound(String)
    case watcherUnavailable
    
    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return "File not found: \(path)"
        case .permissionDenied(let path):
            return "Permission denied: \(path)"
        case .checksumMismatch(let expected, let actual):
            return "Checksum mismatch - expected: \(expected), actual: \(actual)"
        case .atomicWriteFailed(let reason):
            return "Atomic write failed: \(reason)"
        case .invalidPath(let path):
            return "Invalid path: \(path)"
        case .encodingError:
            return "Text encoding error"
        case .watcherError(let reason):
            return "File watcher error: \(reason)"
        case .conflictDetected(let path):
            return "Sync conflict detected: \(path)"
        case .directoryNotFound(let path):
            return "Directory not found: \(path)"
        case .watcherUnavailable:
            return "File system watcher is not available on this platform"
        }
    }
}

public struct Configuration: Sendable {
    public enum MonitoringMode: Sendable {
        case none
        case watch
        case poll(interval: TimeInterval)
    }
    
    public var scanConcurrency: Int = 8
    public var debounceInterval: TimeInterval = 0.1
    public var coalesceWindow: TimeInterval = 0.5
    public var includeHidden: Bool = false
    public var fileExtensions: [String]? = nil
    public var maxCachedFiles: Int = 1000
    public var enableConflictDetection: Bool = true
    public var monitoringMode: MonitoringMode = .none
    public var watchLatency: TimeInterval = 0.5
    
    public static let `default` = Configuration()
    
    public init() {}
}