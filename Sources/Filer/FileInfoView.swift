import SwiftUI
#if os(macOS)
import AppKit
#endif

struct FileInfoView: View {
    @ObservedObject var viewModel: FileSystemViewModel
    
    var body: some View {
        VStack {
            if let file = viewModel.selectedFile {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("File Information")
                            .font(.headline)
                        
                        Divider()
                        
                        InfoRow(label: "Name", value: URL(fileURLWithPath: file.path).lastPathComponent)
                        InfoRow(label: "Size", value: ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                        InfoRow(label: "Modified", value: DateFormatter.localizedString(from: file.modifiedAt, dateStyle: .medium, timeStyle: .medium))
                        InfoRow(label: "Type", value: file.fileType.description)
                        InfoRow(label: "Path", value: file.path)
                        InfoRow(label: "Checksum", value: String(file.checksum.prefix(12)) + "...")
                    }
                    
                    Spacer()
                    
                    VStack(spacing: 8) {
                        #if os(macOS)
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.selectFile(file.path, inFileViewerRootedAtPath: "")
                        }
                        .buttonStyle(.borderedProminent)
                        
                        Button("Open") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: file.path))
                        }
                        .buttonStyle(.bordered)
                        #endif
                    }
                }
                .padding()
            } else {
                VStack {
                    Image(systemName: "info.circle")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text("Select a file to view details")
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Info")
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.body)
                .textSelection(.enabled)
        }
    }
}

extension FileType {
    var description: String {
        switch self {
        case .markdown:
            return "Markdown"
        case .text:
            return "Text"
        case .binary(let ext):
            return ext.uppercased()
        }
    }
}