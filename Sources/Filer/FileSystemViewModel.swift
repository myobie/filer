import Foundation
import SwiftUI

@MainActor
class FileSystemViewModel: ObservableObject {
    @Published var fileSystem: FileSystem?
    @Published var currentSnapshot: FileSystemState?
    @Published var selectedFolderPath: String = ""
    @Published var selectedFilePath: String?
    @Published var isLoading = false
    @Published var error: String?
    
    private var monitoringTask: Task<Void, Never>?
    
    var rootFolders: [FolderState] {
        guard let snapshot = currentSnapshot else { return [] }
        return snapshot.folders.values
            .filter { folder in
                let components = folder.path.components(separatedBy: "/")
                let rootComponents = snapshot.rootPath.components(separatedBy: "/")
                return components.count == rootComponents.count + 1
            }
            .sorted { $0.path < $1.path }
    }
    
    var filesInSelectedFolder: [FileState] {
        guard let snapshot = currentSnapshot else { return [] }
        print("DEBUG: Getting files in folder: '\(selectedFolderPath)'")
        print("DEBUG: Total files in snapshot: \(snapshot.files.count)")
        print("DEBUG: Total folders in snapshot: \(snapshot.folders.count)")
        
        let files = snapshot.files(in: selectedFolderPath)
        print("DEBUG: Files found in selected folder: \(files.count)")
        
        return files.sorted { $0.path < $1.path }
    }
    
    var foldersInSelectedFolder: [FolderState] {
        guard let snapshot = currentSnapshot else { return [] }
        return subfolders(of: selectedFolderPath)
    }
    
    var selectedFile: FileState? {
        guard let snapshot = currentSnapshot,
              let selectedFilePath = selectedFilePath else { return nil }
        return snapshot.file(at: selectedFilePath)
    }
    
    func openFolder(at path: String) async {
        isLoading = true
        error = nil
        
        do {
            var config = Configuration.default
            config.monitoringMode = .watch
            config.includeHidden = false
            
            let fs = try await FileSystem.open(path, configuration: config)
            fileSystem = fs
            currentSnapshot = fs.state
            selectedFolderPath = path
            
            startMonitoring()
        } catch {
            self.error = "Failed to open folder: \(error.localizedDescription)"
        }
        
        isLoading = false
    }
    
    func refresh() async {
        guard let fileSystem = fileSystem else { return }
        do {
            try await fileSystem.refresh()
            currentSnapshot = fileSystem.state
        } catch {
            self.error = "Failed to refresh: \(error.localizedDescription)"
        }
    }
    
    func selectFolder(_ path: String) {
        selectedFolderPath = path
        selectedFilePath = nil
    }
    
    func selectFile(_ path: String) {
        selectedFilePath = path
    }
    
    private func startMonitoring() {
        guard let fileSystem = fileSystem else { return }
        
        monitoringTask?.cancel()
        monitoringTask = Task {
            do {
                for try await update in fileSystem.updates {
                    let newState = currentSnapshot?.applying(update) ?? fileSystem.state
                    currentSnapshot = newState
                }
            } catch {
                self.error = "Monitoring error: \(error.localizedDescription)"
            }
        }
    }
    
    func subfolders(of folderPath: String) -> [FolderState] {
        guard let snapshot = currentSnapshot else { return [] }
        
        print("DEBUG: Looking for subfolders of '\(folderPath)'")
        print("DEBUG: Available folders: \(snapshot.folders.keys.sorted())")
        
        // For immediate children, we want folders that are exactly one level deeper
        let targetPath = folderPath.hasSuffix("/") ? String(folderPath.dropLast()) : folderPath
        
        let result = snapshot.folders.values
            .filter { folder in
                let folderParent = URL(fileURLWithPath: folder.path).deletingLastPathComponent().path
                print("DEBUG: Checking folder '\(folder.path)' with parent '\(folderParent)' against target '\(targetPath)'")
                return folderParent == targetPath
            }
            .sorted { $0.path < $1.path }
        
        print("DEBUG: Found \(result.count) subfolders")
        return result
    }
    
    deinit {
        monitoringTask?.cancel()
    }
}