import SwiftUI

struct FolderTreeView: View {
    @ObservedObject var viewModel: FileSystemViewModel
    @State private var expandedFolders: Set<String> = []
    
    var body: some View {
        VStack {
            if viewModel.isLoading {
                ProgressView("Loading...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let snapshot = viewModel.currentSnapshot {
                List(selection: Binding(
                    get: { viewModel.selectedFolderPath.isEmpty ? nil : viewModel.selectedFolderPath },
                    set: { path in
                        if let path = path {
                            viewModel.selectFolder(path)
                        }
                    }
                )) {
                    FolderRowView(
                        folder: FolderState(
                            path: snapshot.rootPath,
                            fileCount: snapshot.files.count,
                            totalSize: snapshot.files.values.reduce(0) { $0 + $1.size },
                            lastModified: snapshot.timestamp
                        ),
                        level: 0,
                        expandedFolders: $expandedFolders,
                        viewModel: viewModel
                    )
                }
                .onAppear {
                    expandedFolders.insert(snapshot.rootPath)
                    viewModel.selectFolder(snapshot.rootPath)
                }
                .navigationTitle("Folders")
            } else {
                VStack {
                    Image(systemName: "folder")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text("No folder selected")
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct FolderRowView: View {
    let folder: FolderState
    let level: Int
    @Binding var expandedFolders: Set<String>
    @ObservedObject var viewModel: FileSystemViewModel
    
    private var isExpanded: Bool {
        expandedFolders.contains(folder.path)
    }
    
    private var subfolders: [FolderState] {
        viewModel.subfolders(of: folder.path)
    }
    
    private var hasSubfolders: Bool {
        // Always show chevron - we'll check subfolders when expanded
        return true
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                HStack(spacing: 4) {
                    if hasSubfolders {
                        Button(action: toggleExpansion) {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(PlainButtonStyle())
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(.clear)
                    }
                    
                    Image(systemName: "folder.fill")
                        .foregroundColor(.blue)
                    
                    Text(URL(fileURLWithPath: folder.path).lastPathComponent)
                        .truncationMode(.middle)
                }
                .padding(.leading, CGFloat(level * 16))
                
                Spacer()
            }
            .contentShape(Rectangle())
            .padding(.vertical, 4)
            .onTapGesture {
                viewModel.selectFolder(folder.path)
            }
            
            if isExpanded {
                ForEach(subfolders, id: \.path) { subfolder in
                    FolderRowView(
                        folder: subfolder,
                        level: level + 1,
                        expandedFolders: $expandedFolders,
                        viewModel: viewModel
                    )
                }
            }
        }
    }
    
    private func toggleExpansion() {
        if isExpanded {
            expandedFolders.remove(folder.path)
        } else {
            expandedFolders.insert(folder.path)
        }
    }
}