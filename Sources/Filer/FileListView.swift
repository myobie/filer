import SwiftUI
import UniformTypeIdentifiers

enum FileSystemItem: Identifiable {
    case file(FileState)
    case folder(FolderState)
    
    var id: String {
        switch self {
        case .file(let file): return file.path
        case .folder(let folder): return folder.path
        }
    }
    
    var name: String {
        switch self {
        case .file(let file): return URL(fileURLWithPath: file.path).lastPathComponent
        case .folder(let folder): return URL(fileURLWithPath: folder.path).lastPathComponent
        }
    }
    
    var path: String {
        switch self {
        case .file(let file): return file.path
        case .folder(let folder): return folder.path
        }
    }
}

struct FileListView: View {
    @ObservedObject var viewModel: FileSystemViewModel
    
    var items: [FileSystemItem] {
        var allItems: [FileSystemItem] = []
        
        // Add folders first
        allItems.append(contentsOf: viewModel.foldersInSelectedFolder.map { .folder($0) })
        
        // Add files
        allItems.append(contentsOf: viewModel.filesInSelectedFolder.map { .file($0) })
        
        return allItems.sorted { $0.name < $1.name }
    }
    
    var body: some View {
        VStack {
            if viewModel.isLoading {
                ProgressView("Loading files...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.currentSnapshot == nil {
                VStack {
                    Image(systemName: "doc.text")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text("Select a folder to view files")
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(items, selection: Binding(
                    get: { viewModel.selectedFilePath },
                    set: { path in
                        if let path = path {
                            viewModel.selectFile(path)
                        }
                    }
                )) { item in
                    FileSystemItemRowView(item: item, viewModel: viewModel)
                        .onDrag {
                            let url = URL(fileURLWithPath: item.path)
                            return NSItemProvider(object: url as NSURL)
                        }
                        .contextMenu {
                            #if os(macOS)
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.selectFile(item.path, inFileViewerRootedAtPath: "")
                            }
                            Button("Open") {
                                NSWorkspace.shared.open(URL(fileURLWithPath: item.path))
                            }
                            #endif
                        }
                }
                .navigationTitle("Files in \(URL(fileURLWithPath: viewModel.selectedFolderPath).lastPathComponent)")
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                    handleDrop(providers: providers)
                }
            }
        }
    }
    
    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                    if let data = item as? Data,
                       let url = URL(dataRepresentation: data, relativeTo: nil) {
                        Task { @MainActor in
                            await copyFile(from: url, to: viewModel.selectedFolderPath)
                        }
                    }
                }
            }
        }
        return true
    }
    
    private func copyFile(from sourceURL: URL, to destinationFolder: String) async {
        let fileName = sourceURL.lastPathComponent
        let destinationURL = URL(fileURLWithPath: destinationFolder).appendingPathComponent(fileName)
        
        do {
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        } catch {
            await MainActor.run {
                viewModel.error = "Failed to copy file: \(error.localizedDescription)"
            }
        }
    }
}

struct FileSystemItemRowView: View {
    let item: FileSystemItem
    @ObservedObject var viewModel: FileSystemViewModel
    
    private var icon: String {
        switch item {
        case .folder:
            return "folder.fill"
        case .file(let file):
            switch file.fileType {
            case .markdown:
                return "doc.text"
            case .text:
                return "doc.plaintext"
            case .binary(let ext):
                switch ext.lowercased() {
                case "jpg", "jpeg", "png", "gif", "heic":
                    return "photo"
                case "pdf":
                    return "doc.richtext"
                case "zip", "tar", "gz":
                    return "archivebox"
                case "mp3", "wav", "m4a":
                    return "music.note"
                case "mp4", "mov", "avi":
                    return "video"
                default:
                    return "doc"
                }
            }
        }
    }
    
    private var subtitle: String {
        switch item {
        case .folder:
            return "Folder"
        case .file(let file):
            return "\(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)) • \(file.modifiedAt.formatted(.relative(presentation: .numeric)))"
        }
    }
    
    var body: some View {
        HStack {
            Image(systemName: icon)
                .foregroundColor(.blue)
            
            VStack(alignment: .leading) {
                Text(item.name)
                    .font(.body)
                
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Spacer()
        }
        .padding(.vertical, 6)
        .onTapGesture(count: 2) {
            if case .folder(let folder) = item {
                viewModel.selectFolder(folder.path)
            }
        }
    }
}