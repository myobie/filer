# Filer - File System Browser

A minimal, reactive file browser built with SwiftUI and the Swifs package.

## Features

- **Three-pane layout**: Folder tree, file list, and file info
- **Reactive updates**: UI automatically updates when files change
- **Drag and drop**: Drag files out of the app or drop files in
- **Cross-platform**: Built for macOS, iOS, and iPadOS
- **Context menus**: Right-click files for quick actions

## Running the App

```bash
swift run Filer
```

## Usage

1. Click "Open Folder" to select a root directory
2. Expand/collapse folders in the left pane
3. Select a folder to view its files in the center pane
4. Select a file to view details in the right pane
5. Drag files out to copy them to other applications
6. Drop files into a folder to copy them

## Architecture

- Uses the Swifs package for reactive file system monitoring
- Built with SwiftUI for cross-platform compatibility
- Leverages FSEvents on macOS for efficient file watching
- Falls back to polling on iOS/iPadOS platforms

## Dependencies

- Swifs package (included directly in source)
- SwiftUI
- UniformTypeIdentifiers