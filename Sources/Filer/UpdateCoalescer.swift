import Foundation

public struct UpdateCoalescer {
    
    public init() {}
    
    public func coalesce(_ updates: [StateUpdate]) -> [StateUpdate] {
        guard !updates.isEmpty else { return [] }
        
        var pathToHistory: [String: [StateUpdate]] = [:]
        
        for update in updates.sorted(by: { $0.timestamp < $1.timestamp }) {
            for path in update.affectedPaths {
                pathToHistory[path, default: []].append(update)
            }
        }
        
        var finalUpdates: [String: StateUpdate] = [:]
        
        for (path, pathUpdates) in pathToHistory {
            if let finalUpdate = coalesceSinglePath(path: path, updates: pathUpdates) {
                finalUpdates[path] = finalUpdate
            }
        }
        
        return Array(finalUpdates.values).sorted { $0.timestamp < $1.timestamp }
    }
    
    func coalesceSinglePath(path: String, updates: [StateUpdate]) -> StateUpdate? {
        var netEffect: NetEffect = .none
        var latestFile: FileState? = nil
        var latestTimestamp = Date.distantPast
        
        for update in updates.sorted(by: { $0.timestamp < $1.timestamp }) {
            latestTimestamp = max(latestTimestamp, update.timestamp)
            
            switch update {
            case .fileCreated(let file) where file.path == path:
                netEffect = .created
                latestFile = file
                
            case .fileModified(let file) where file.path == path:
                if netEffect == .none {
                    netEffect = .modified
                }
                latestFile = file
                
            case .fileDeleted(let deletePath, _) where deletePath == path:
                if netEffect == .created {
                    netEffect = .none
                } else {
                    netEffect = .deleted
                }
                latestFile = nil
                
            case .fileMoved(let from, let to) where from == path:
                if netEffect == .created {
                    netEffect = .none
                } else {
                    netEffect = .deleted
                }
                latestFile = nil
                
            case .fileMoved(let from, let to) where to.path == path:
                if netEffect == .none {
                    netEffect = .created
                } else {
                    netEffect = .created
                }
                latestFile = to
                
            default:
                continue
            }
        }
        
        switch netEffect {
        case .none:
            return nil
        case .created:
            guard let file = latestFile else { return nil }
            return .fileCreated(file)
        case .modified:
            guard let file = latestFile else { return nil }
            return .fileModified(file)
        case .deleted:
            return .fileDeleted(path: path, at: latestTimestamp)
        }
    }
    
    private enum NetEffect {
        case none
        case created
        case modified
        case deleted
    }
}

extension UpdateCoalescer {
    public static func coalesceUpdates(_ updates: [StateUpdate]) -> [StateUpdate] {
        return UpdateCoalescer().coalesce(updates)
    }
}