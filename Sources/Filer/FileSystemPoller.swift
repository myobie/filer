import Foundation

@MainActor
public class FileSystemPoller: @unchecked Sendable {
    private var timer: Timer?
    private weak var fileSystem: FileSystem?
    private var isPolling = false
    
    public init() {}
    
    deinit {
        // Clean up timer directly in deinit since we can't call async methods
        timer?.invalidate()
        timer = nil
    }
    
    public func startPolling(
        fileSystem: FileSystem,
        interval: TimeInterval
    ) {
        guard !isPolling else { return }
        
        self.fileSystem = fileSystem
        self.isPolling = true
        
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self, weak fileSystem] _ in
            Task { @MainActor in
                guard let fileSystem = fileSystem else {
                    self?.stopPolling()
                    return
                }
                
                try? await fileSystem.refresh()
            }
        }
    }
    
    public func stopPolling() {
        guard isPolling else { return }
        
        timer?.invalidate()
        timer = nil
        fileSystem = nil
        isPolling = false
    }
}