import Foundation
import Combine
import CryptoKit

@MainActor
public class MockFileSystem: ObservableObject {
    @Published public private(set) var state: FileSystemState
    public let initialSnapshot: FileSystemState
    
    private let updateSubject = PassthroughSubject<StateUpdate, Never>()
    private let updateContinuation: AsyncStream<StateUpdate>.Continuation
    
    public let updates: AsyncStream<StateUpdate>
    public let updatePublisher: AnyPublisher<StateUpdate, Never>
    
    private var updateHistory: [StateUpdate] = []
    private let coalescer = UpdateCoalescer()
    
    public init(rootPath: String = "/mock", initialFiles: [String: Data] = [:]) {
        let (stream, continuation) = AsyncStream<StateUpdate>.makeStream()
        self.updates = stream
        self.updateContinuation = continuation
        self.updatePublisher = updateSubject.eraseToAnyPublisher()
        
        let files = Dictionary(uniqueKeysWithValues: initialFiles.map { (path, data) in
            let fileState = FileState(
                path: path,
                checksum: Self.calculateChecksum(data),
                size: Int64(data.count),
                modifiedAt: Date(),
                fileType: Self.determineFileType(path: path),
                exists: true
            )
            return (path, fileState)
        })
        
        let initialState = FileSystemState(
            rootPath: rootPath,
            files: files,
            folders: [:],
            version: 0,
            timestamp: Date()
        )
        
        self.initialSnapshot = initialState
        self.state = initialState
    }
    
    public func simulateCreate(_ path: String, data: Data, timestamp: Date = Date()) {
        let file = FileState(
            path: path,
            checksum: Self.calculateChecksum(data),
            size: Int64(data.count),
            modifiedAt: timestamp,
            fileType: Self.determineFileType(path: path),
            exists: true
        )
        
        let update = StateUpdate.fileCreated(file)
        applyUpdate(update)
    }
    
    public func simulateModify(_ path: String, data: Data, timestamp: Date = Date()) {
        let file = FileState(
            path: path,
            checksum: Self.calculateChecksum(data),
            size: Int64(data.count),
            modifiedAt: timestamp,
            fileType: Self.determineFileType(path: path),
            exists: true
        )
        
        let update = StateUpdate.fileModified(file)
        applyUpdate(update)
    }
    
    public func simulateDelete(_ path: String, timestamp: Date = Date()) {
        let update = StateUpdate.fileDeleted(path: path, at: timestamp)
        applyUpdate(update)
    }
    
    public func simulateMove(from: String, to: String, timestamp: Date = Date()) {
        guard let existingFile = state.file(at: from) else {
            return
        }
        
        let newFile = FileState(
            path: to,
            checksum: existingFile.checksum,
            size: existingFile.size,
            modifiedAt: timestamp,
            fileType: Self.determineFileType(path: to),
            exists: true
        )
        
        let update = StateUpdate.fileMoved(from: from, to: newFile)
        applyUpdate(update)
    }
    
    public func simulateBatch(_ operations: [() -> Void]) {
        var batchUpdates: [StateUpdate] = []
        let originalHistoryCount = updateHistory.count
        
        for operation in operations {
            let beforeCount = updateHistory.count
            operation()
            
            if updateHistory.count > beforeCount {
                batchUpdates.append(contentsOf: updateHistory.suffix(updateHistory.count - beforeCount))
            }
        }
        
        updateHistory.removeLast(updateHistory.count - originalHistoryCount)
        
        if !batchUpdates.isEmpty {
            for update in batchUpdates {
                updateHistory.append(update)
            }
        }
    }
    
    public var fullUpdateHistory: [StateUpdate] {
        return updateHistory
    }
    
    public func coalescedHistory() -> [StateUpdate] {
        return coalescer.coalesce(updateHistory)
    }
    
    public func resetToSnapshot() {
        state = initialSnapshot
        updateHistory.removeAll()
    }
    
    private func applyUpdate(_ update: StateUpdate) {
        updateHistory.append(update)
        state = state.applying(update)
        
        updateSubject.send(update)
        updateContinuation.yield(update)
    }
    
    nonisolated public static func calculateChecksum(_ data: Data) -> String {
        let hash = SHA256.hash(data: data)
        return hash.compactMap { String(format: "%02x", $0) }.joined()
    }
    
    nonisolated public static func determineFileType(path: String) -> FileType {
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
}