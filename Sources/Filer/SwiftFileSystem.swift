import Foundation
import Combine

@MainActor
public class FileSystem: ObservableObject {
    
    public let rootPath: String
    public let initialSnapshot: FileSystemState
    @Published public private(set) var state: FileSystemState
    
    private let updateSubject = PassthroughSubject<StateUpdate, Never>()
    private let updateContinuation: AsyncStream<StateUpdate>.Continuation
    
    public let updates: AsyncStream<StateUpdate>
    public let updatePublisher: AnyPublisher<StateUpdate, Never>
    
    #if os(macOS)
    private let watcher: FileSystemWatcher?
    #endif
    
    private let poller: FileSystemPoller?
    private let configuration: Configuration
    private var recentWrites: [String: Date] = [:]
    private var checksumCache: [String: (checksum: String, size: Int64, modifiedAt: Date)] = [:]
    
    private init(
        rootPath: String, 
        initialState: FileSystemState, 
        updateStream: (AsyncStream<StateUpdate>, AsyncStream<StateUpdate>.Continuation),
        configuration: Configuration
    ) {
        self.rootPath = rootPath
        self.initialSnapshot = initialState
        self.state = initialState
        self.updates = updateStream.0
        self.updateContinuation = updateStream.1
        self.updatePublisher = updateSubject.eraseToAnyPublisher()
        self.configuration = configuration
        
        // Initialize monitoring based on mode
        switch configuration.monitoringMode {
        case .none:
            #if os(macOS)
            self.watcher = nil
            #endif
            self.poller = nil
        case .watch:
            #if os(macOS)
            self.watcher = FileSystemWatcher()
            #endif
            self.poller = nil
        case .poll:
            #if os(macOS)
            self.watcher = nil
            #endif
            self.poller = FileSystemPoller()
        }
        
        // Initialize checksum cache from initial state
        for file in initialState.files.values {
            checksumCache[file.path] = (checksum: file.checksum, size: file.size, modifiedAt: file.modifiedAt)
        }
    }
    
    public static func open(
        _ path: String,
        configuration: Configuration = .default
    ) async throws -> FileSystem {
        guard FileManager.default.fileExists(atPath: path) else {
            throw FileSystemError.directoryNotFound(path)
        }
        
        let updateStream = AsyncStream<StateUpdate>.makeStream()
        let initialState = try await scanDirectory(path, configuration: configuration)
        
        let fileSystem = FileSystem(
            rootPath: initialState.rootPath,
            initialState: initialState,
            updateStream: updateStream,
            configuration: configuration
        )
        
        // Start monitoring based on configured mode
        switch configuration.monitoringMode {
        case .none:
            break // No monitoring
        case .watch:
            #if os(macOS)
            try await fileSystem.startWatching()
            #else
            print("Warning: File watching not available on this platform")
            #endif
        case .poll(let interval):
            fileSystem.startPolling(interval: interval)
        }
        
        return fileSystem
    }
    
    private static func scanDirectory(
        _ path: String, 
        configuration: Configuration, 
        checksumCache: [String: (checksum: String, size: Int64, modifiedAt: Date)]? = nil
    ) async throws -> FileSystemState {
        
        let url = URL(fileURLWithPath: path)
        let resourceKeys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        
        return try await withCheckedThrowingContinuation { continuation in
            Task.detached {
                do {
                    guard let enumerator = FileManager.default.enumerator(
                        at: url,
                        includingPropertiesForKeys: resourceKeys,
                        options: configuration.includeHidden ? [] : [.skipsHiddenFiles],
                        errorHandler: nil
                    ) else {
                        continuation.resume(throwing: FileSystemError.directoryNotFound(path))
                        return
                    }
                    
                    var files: [String: FileState] = [:]
                    var folders: [String: FolderState] = [:]
                    let actualRootPath = URL(fileURLWithPath: path).standardized.path
                    
                    for case let fileURL as URL in enumerator {
                        let resourceValues = try fileURL.resourceValues(forKeys: Set(resourceKeys))
                        
                        // Handle directories
                        if resourceValues.isDirectory == true {
                            let folderPath = fileURL.standardized.path
                            folders[folderPath] = FolderState(
                                path: folderPath,
                                fileCount: 0, // Will be updated later
                                totalSize: 0,
                                lastModified: resourceValues.contentModificationDate ?? Date()
                            )
                            continue
                        }
                        
                        guard resourceValues.isRegularFile == true else { continue }
                        
                        let filePath = fileURL.standardized.path
                        let fileExtension = "." + fileURL.pathExtension.lowercased()
                        
                        if let allowedExtensions = configuration.fileExtensions,
                           !allowedExtensions.contains(fileExtension) {
                            continue
                        }
                        
                        let size = resourceValues.fileSize.map(Int64.init) ?? 0
                        let modifiedAt = resourceValues.contentModificationDate ?? Date()
                        
                        // Try to use cached checksum if file hasn't changed
                        let checksum: String
                        if let cache = checksumCache,
                           let cachedInfo = cache[filePath],
                           cachedInfo.size == size && cachedInfo.modifiedAt == modifiedAt {
                            checksum = cachedInfo.checksum
                        } else {
                            let data = try Data(contentsOf: fileURL)
                            checksum = Self.calculateChecksum(data)
                        }
                        
                        let fileType = Self.determineFileType(path: filePath)
                        
                        files[filePath] = FileState(
                            path: filePath,
                            checksum: checksum,
                            size: size,
                            modifiedAt: modifiedAt,
                            fileType: fileType
                        )
                    }
                    
                    let rootPath = actualRootPath
                    
                    let finalState = FileSystemState(
                        rootPath: rootPath,
                        files: files,
                        folders: folders,
                        version: 0,
                        timestamp: Date()
                    )
                    
                    continuation.resume(returning: finalState)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
    
    nonisolated private static func calculateChecksum(_ data: Data) -> String {
        let hash = SHA256.hash(data: data)
        return hash.compactMap { String(format: "%02x", $0) }.joined()
    }
    
    nonisolated private static func determineFileType(path: String) -> FileType {
        let pathURL = URL(fileURLWithPath: path)
        let fileExtension = pathURL.pathExtension.lowercased()
        
        switch fileExtension {
        case "md", "markdown":
            return .markdown
        case "txt", "text":
            return .text
        default:
            return .binary(extension: fileExtension)
        }
    }
    
    public func exists(_ path: String) -> Bool {
        return state.file(at: path)?.exists == true
    }
    
    public func file(at path: String) -> FileState? {
        return state.file(at: path)
    }
    
    public func files(in folder: String) -> [FileState] {
        return state.files(in: folder)
    }
    
    public func search(pattern: String) -> [FileState] {
        return state.files(matching: pattern)
    }
    
    public func refresh() async throws {
        let newState = try await Self.scanDirectory(rootPath, configuration: configuration, checksumCache: checksumCache)
        let updates = computeStateDiff(from: state, to: newState)
        
        // Update checksum cache from new state
        checksumCache.removeAll()
        for file in newState.files.values {
            checksumCache[file.path] = (checksum: file.checksum, size: file.size, modifiedAt: file.modifiedAt)
        }
        
        // Publish each update through the normal flow
        for update in updates {
            publishUpdate(update)
        }
    }
    
    private func computeStateDiff(from oldState: FileSystemState, to newState: FileSystemState) -> [StateUpdate] {
        var updates: [StateUpdate] = []
        
        // Track all paths from both states
        let oldPaths = Set(oldState.files.keys)
        let newPaths = Set(newState.files.keys)
        
        // Files that exist in both - check for modifications or moves
        let commonPaths = oldPaths.intersection(newPaths)
        for path in commonPaths {
            let oldFile = oldState.files[path]!
            let newFile = newState.files[path]!
            
            if oldFile.checksum != newFile.checksum {
                updates.append(.fileModified(newFile))
            }
        }
        
        // New files (created)
        let addedPaths = newPaths.subtracting(oldPaths)
        for path in addedPaths {
            updates.append(.fileCreated(newState.files[path]!))
        }
        
        // Deleted files
        let deletedPaths = oldPaths.subtracting(newPaths)
        
        // Check for moves (deleted file with same checksum appears elsewhere)
        var remainingDeleted = deletedPaths
        for deletedPath in deletedPaths {
            let deletedFile = oldState.files[deletedPath]!
            
            // Look for a new file with the same checksum
            if let movedPath = addedPaths.first(where: { newPath in
                newState.files[newPath]!.checksum == deletedFile.checksum
            }) {
                // It's a move, not a delete+create
                let movedFile = newState.files[movedPath]!
                updates.append(.fileMoved(from: deletedPath, to: movedFile))
                
                // Remove from delete and create lists
                remainingDeleted.remove(deletedPath)
                if let createIndex = updates.firstIndex(where: { 
                    if case .fileCreated(let file) = $0 { return file.path == movedPath }
                    return false
                }) {
                    updates.remove(at: createIndex)
                }
            }
        }
        
        // Remaining deletes (not moves)
        for path in remainingDeleted {
            updates.append(.fileDeleted(path: path, at: Date()))
        }
        
        return updates.sorted { $0.timestamp < $1.timestamp }
    }
    
    public func read(_ path: String) async throws -> Data {
        guard let fileState = file(at: path), fileState.exists else {
            throw FileSystemError.fileNotFound(path)
        }
        
        let normalizedPath = URL(fileURLWithPath: path).standardized.path
        let data = try Data(contentsOf: URL(fileURLWithPath: normalizedPath))
        
        let actualChecksum = Self.calculateChecksum(data)
        guard actualChecksum == fileState.checksum else {
            throw FileSystemError.checksumMismatch(expected: fileState.checksum, actual: actualChecksum)
        }
        
        return data
    }
    
    public func readText(_ path: String) async throws -> String {
        let data = try await read(path)
        guard let text = String(data: data, encoding: .utf8) else {
            throw FileSystemError.encodingError
        }
        return text
    }
    
    public func write(
        _ data: Data,
        to path: String,
        expectedChecksum: String? = nil
    ) async throws {
        let normalizedPath = URL(fileURLWithPath: path).standardized.path
        let url = URL(fileURLWithPath: normalizedPath)
        
        if let expectedChecksum = expectedChecksum {
            if let existingFile = file(at: path) {
                guard existingFile.checksum == expectedChecksum else {
                    throw FileSystemError.conflictDetected(path: path)
                }
            }
        }
        
        // Ensure parent directory exists
        let parentDirectory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDirectory, withIntermediateDirectories: true, attributes: nil)
        
        let tempURL = url.appendingPathExtension("tmp.\(UUID().uuidString)")
        
        do {
            try data.write(to: tempURL)
            
            _ = try FileManager.default.replaceItem(
                at: url,
                withItemAt: tempURL,
                backupItemName: nil,
                options: [],
                resultingItemURL: nil
            )
            
            let newChecksum = Self.calculateChecksum(data)
            let fileType = Self.determineFileType(path: normalizedPath)
            let modifiedAt = Date()
            
            let newFileState = FileState(
                path: normalizedPath,
                checksum: newChecksum,
                size: Int64(data.count),
                modifiedAt: modifiedAt,
                fileType: fileType
            )
            
            let update: StateUpdate
            if file(at: path) == nil {
                update = .fileCreated(newFileState)
            } else {
                update = .fileModified(newFileState)
            }
            
            // Update checksum cache
            checksumCache[normalizedPath] = (checksum: newFileState.checksum, size: newFileState.size, modifiedAt: newFileState.modifiedAt)
            
            markRecentWrite(normalizedPath)
            publishUpdate(update)
            
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw FileSystemError.atomicWriteFailed(error.localizedDescription)
        }
    }
    
    public func writeText(
        _ text: String,
        to path: String,
        expectedChecksum: String? = nil
    ) async throws {
        guard let data = text.data(using: .utf8) else {
            throw FileSystemError.encodingError
        }
        try await write(data, to: path, expectedChecksum: expectedChecksum)
    }
    
    public func delete(
        _ path: String,
        expectedChecksum: String? = nil
    ) async throws {
        guard let fileState = file(at: path), fileState.exists else {
            throw FileSystemError.fileNotFound(path)
        }
        
        if let expectedChecksum = expectedChecksum {
            guard fileState.checksum == expectedChecksum else {
                throw FileSystemError.conflictDetected(path: path)
            }
        }
        
        let normalizedPath = URL(fileURLWithPath: path).standardized.path
        try FileManager.default.removeItem(at: URL(fileURLWithPath: normalizedPath))
        
        // Remove from checksum cache
        checksumCache.removeValue(forKey: normalizedPath)
        
        markRecentWrite(normalizedPath)
        let update = StateUpdate.fileDeleted(path: normalizedPath, at: Date())
        publishUpdate(update)
    }
    
    public func move(
        from sourcePath: String,
        to destinationPath: String,
        expectedChecksum: String? = nil
    ) async throws {
        guard let fileState = file(at: sourcePath), fileState.exists else {
            throw FileSystemError.fileNotFound(sourcePath)
        }
        
        if let expectedChecksum = expectedChecksum {
            guard fileState.checksum == expectedChecksum else {
                throw FileSystemError.conflictDetected(path: sourcePath)
            }
        }
        
        if file(at: destinationPath)?.exists == true {
            throw FileSystemError.conflictDetected(path: destinationPath)
        }
        
        let normalizedSourcePath = URL(fileURLWithPath: sourcePath).standardized.path
        let normalizedDestinationPath = URL(fileURLWithPath: destinationPath).standardized.path
        
        let sourceURL = URL(fileURLWithPath: normalizedSourcePath)
        let destinationURL = URL(fileURLWithPath: normalizedDestinationPath)
        
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        
        try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
        
        let movedFileState = FileState(
            path: normalizedDestinationPath,
            checksum: fileState.checksum,
            size: fileState.size,
            modifiedAt: Date(),
            fileType: fileState.fileType
        )
        
        // Update checksum cache for move
        checksumCache.removeValue(forKey: normalizedSourcePath)
        checksumCache[normalizedDestinationPath] = (checksum: movedFileState.checksum, size: movedFileState.size, modifiedAt: movedFileState.modifiedAt)
        
        markRecentWrite(normalizedSourcePath)
        markRecentWrite(normalizedDestinationPath)
        let update = StateUpdate.fileMoved(from: normalizedSourcePath, to: movedFileState)
        publishUpdate(update)
    }
    
    @MainActor
    private func publishUpdate(_ update: StateUpdate) {
        state = state.applying(update)
        updateSubject.send(update)
        updateContinuation.yield(update)
    }
    
    #if os(macOS)
    private func startWatching() async throws {
        guard let watcher = watcher else { return }
        
        try watcher.startWatching(
            rootPath: rootPath,
            configuration: configuration
        ) { [weak self] path, eventType in
            Task { @MainActor in
                await self?.handleExternalChange(path: path, eventType: eventType)
            }
        }
    }
    #endif
    
    private func startPolling(interval: TimeInterval) {
        poller?.startPolling(fileSystem: self, interval: interval)
    }
    
    private func markRecentWrite(_ path: String) {
        recentWrites[path] = Date()
        
        // Clean up old entries (older than 2 seconds)
        let cutoff = Date().addingTimeInterval(-2.0)
        recentWrites = recentWrites.filter { $0.value > cutoff }
    }
    
    private func isRecentWrite(_ path: String) -> Bool {
        guard let writeTime = recentWrites[path] else { return false }
        return Date().timeIntervalSince(writeTime) < 1.0
    }
    
    private func handleExternalChange(path: String, eventType: FileSystemWatcher.FSEventType) async {
        // Ignore our own recent writes
        guard !isRecentWrite(path) else { return }
        
        switch eventType {
        case .created, .modified:
            await handleExternalFileChange(path: path)
        case .deleted:
            await handleExternalFileDeleted(path: path)
        case .moved:
            await handleExternalFileChange(path: path)
        }
    }
    
    private func handleExternalFileChange(path: String) async {
        // Re-scan the file to get current state
        guard let newFileState = await rescanFile(path: path) else {
            // File doesn't exist or can't be read - treat as deleted
            await handleExternalFileDeleted(path: path)
            return
        }
        
        let currentFile = state.file(at: path)
        
        let update: StateUpdate
        if let current = currentFile {
            // File existed before - check if actually changed
            guard current.checksum != newFileState.checksum else { return }
            update = .fileModified(newFileState)
        } else {
            // New file
            update = .fileCreated(newFileState)
        }
        
        publishUpdate(update)
    }
    
    private func handleExternalFileDeleted(path: String) async {
        guard state.file(at: path) != nil else { return }
        let update = StateUpdate.fileDeleted(path: path, at: Date())
        publishUpdate(update)
    }
    
    private func rescanFile(path: String) async -> FileState? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        
        do {
            let url = URL(fileURLWithPath: path)
            let resourceKeys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
            let resourceValues = try url.resourceValues(forKeys: Set(resourceKeys))
            
            guard resourceValues.isRegularFile == true else { return nil }
            
            let data = try Data(contentsOf: url)
            let checksum = Self.calculateChecksum(data)
            let size = resourceValues.fileSize.map(Int64.init) ?? 0
            let modifiedAt = resourceValues.contentModificationDate ?? Date()
            let fileType = Self.determineFileType(path: path)
            
            return FileState(
                path: path,
                checksum: checksum,
                size: size,
                modifiedAt: modifiedAt,
                fileType: fileType
            )
        } catch {
            return nil
        }
    }
    
    public func close() {
        #if os(macOS)
        watcher?.stopWatching()
        #endif
        poller?.stopPolling()
        updateContinuation.finish()
    }
}

import CryptoKit

