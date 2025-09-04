import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = FileSystemViewModel()
    @State private var showingFolderPicker = false
    
    var body: some View {
        NavigationSplitView {
            FolderTreeView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 300)
        } content: {
            FileListView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 300, ideal: 500, max: .infinity)
        } detail: {
            FileInfoView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 350)
        }
        .toolbar {
            ToolbarItem {
                Button("Open Folder") {
                    showingFolderPicker = true
                }
            }
        }
        .fileImporter(
            isPresented: $showingFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    Task {
                        await viewModel.openFolder(at: url.path)
                    }
                }
            case .failure(let error):
                viewModel.error = "Failed to select folder: \(error.localizedDescription)"
            }
        }
        .alert("Error", isPresented: .constant(viewModel.error != nil)) {
            Button("OK") {
                viewModel.error = nil
            }
        } message: {
            if let error = viewModel.error {
                Text(error)
            }
        }
    }
}