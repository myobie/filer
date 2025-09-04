import Foundation

#if canImport(Darwin)
import Darwin
#endif

public class FileSystemWatcher: @unchecked Sendable {
    
    #if canImport(Darwin)
    private var fsEventStream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "FileSystemWatcher", qos: .utility)
    #endif
    
    private var isWatching = false
    private var rootPath: String?
    private var configuration: Configuration?
    private var onChange: ((String, FSEventType) -> Void)?
    
    public enum FSEventType {
        case created
        case modified
        case deleted
        case moved
    }
    
    public init() {}
    
    deinit {
        // Can't call async methods in deinit, so just clean up FSEventStream directly
        #if canImport(Darwin)
        if let stream = fsEventStream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        #endif
    }
    
    @MainActor
    public func startWatching(
        rootPath: String,
        configuration: Configuration,
        onChange: @escaping (String, FSEventType) -> Void
    ) throws {
        guard !isWatching else { return }
        
        self.rootPath = rootPath
        self.configuration = configuration
        self.onChange = onChange
        
        #if canImport(Darwin)
        try startFSEventsWatching(rootPath: rootPath, configuration: configuration)
        #else
        throw FileSystemError.watcherUnavailable
        #endif
        
        isWatching = true
    }
    
    @MainActor
    public func stopWatching() {
        guard isWatching else { return }
        
        #if canImport(Darwin)
        stopFSEventsWatching()
        #endif
        
        isWatching = false
        rootPath = nil
        configuration = nil
        onChange = nil
    }
    
    #if canImport(Darwin)
    private func startFSEventsWatching(rootPath: String, configuration: Configuration) throws {
        let pathsToWatch = [rootPath] as CFArray
        
        let callback: FSEventStreamCallback = { streamRef, clientCallBackInfo, numEvents, eventPaths, eventFlags, eventIds in
            guard let info = clientCallBackInfo else { return }
            
            let watcher = Unmanaged<FileSystemWatcher>.fromOpaque(info).takeUnretainedValue()
            
            // Copy data before passing to async context
            let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as! [String]
            let flagsArray = Array(UnsafeBufferPointer(start: eventFlags, count: numEvents))
            
            Task { @MainActor in
                watcher.handleFSEventsSync(
                    paths: paths,
                    flags: flagsArray
                )
            }
        }
        
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        
        fsEventStream = FSEventStreamCreate(
            nil,
            callback,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            configuration.watchLatency,
            FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagFileEvents |
                kFSEventStreamCreateFlagUseCFTypes |
                kFSEventStreamCreateFlagNoDefer
            )
        )
        
        guard let stream = fsEventStream else {
            throw FileSystemError.watcherUnavailable
        }
        
        FSEventStreamSetDispatchQueue(stream, queue)
        
        if !FSEventStreamStart(stream) {
            FSEventStreamRelease(stream)
            fsEventStream = nil
            throw FileSystemError.watcherUnavailable
        }
    }
    
    private func stopFSEventsWatching() {
        guard let stream = fsEventStream else { return }
        
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        fsEventStream = nil
    }
    
    @MainActor
    private func handleFSEventsSync(
        paths: [String],
        flags: [FSEventStreamEventFlags]
    ) {
        guard let config = configuration,
              let rootPath = rootPath,
              let onChange = onChange else { return }
        
        for i in 0..<paths.count {
            let path = paths[i]
            let eventFlags = flags[i]
            
            // Skip if not within our root path (handle macOS /var vs /private/var)
            let normalizedPath = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            let normalizedRoot = URL(fileURLWithPath: rootPath).resolvingSymlinksInPath().path
            
            guard normalizedPath.hasPrefix(normalizedRoot) else { continue }
            
            // Skip directories (we only care about files)
            guard !isDirectory(path) else { continue }
            
            // Check if we should include hidden files
            if !config.includeHidden && isHiddenFile(path) {
                continue
            }
            
            // Check file extensions if specified
            if let allowedExtensions = config.fileExtensions {
                let fileExtension = "." + URL(fileURLWithPath: path).pathExtension.lowercased()
                guard allowedExtensions.contains(fileExtension) else { continue }
            }
            
            let eventType = determineEventType(from: eventFlags)
            onChange(normalizedPath, eventType)
        }
    }
    
    private func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        return isDir.boolValue
    }
    
    private func isHiddenFile(_ path: String) -> Bool {
        let filename = URL(fileURLWithPath: path).lastPathComponent
        return filename.hasPrefix(".")
    }
    
    private func determineEventType(from flags: FSEventStreamEventFlags) -> FSEventType {
        if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated) != 0 {
            return .created
        } else if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved) != 0 {
            return .deleted
        } else if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed) != 0 {
            return .moved
        } else {
            return .modified
        }
    }
    #endif
}