import CrateLoomCore
import SwiftUI

struct ArchiveBrowserView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    @State private var selection: EntryTreeNode.ID?

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    var body: some View {
        Group {
            if viewModel.isLoading {
                ProgressView("Opening Archive…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let contents = viewModel.contents {
                archiveTable(contents)
            } else {
                emptyState
            }
        }
        .navigationTitle(viewModel.contents?.url.lastPathComponent ?? "CrateLoom")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let contents = viewModel.contents {
                    Text(contents.format.rawValue.uppercased())
                        .font(.caption.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
                Button {
                    viewModel.presentOpenPanel()
                } label: {
                    Label("Open Archive", systemImage: "folder.badge.plus")
                }
            }
        }
        .alert("Unable to Open Archive", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                viewModel.errorMessage = nil
            }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .frame(minWidth: 720, minHeight: 460)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Archive Open", systemImage: "archivebox")
        } description: {
            Text("Open a .zip or .7z Archive to browse its Entries.")
        } actions: {
            Button("Open Archive…") {
                viewModel.presentOpenPanel()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func archiveTable(_ contents: ArchiveContents) -> some View {
        Table(of: EntryTreeNode.self, selection: $selection) {
            TableColumn("Name") { node in
                Label(
                    node.name,
                    systemImage: node.isDirectory ? "folder.fill" : "doc"
                )
            }
            .width(min: 240, ideal: 340)

            TableColumn("Size") { node in
                Text(node.isDirectory ? "—" : Self.byteFormatter.string(fromByteCount: Int64(node.uncompressedSize)))
                    .monospacedDigit()
                    .foregroundStyle(node.isDirectory ? .secondary : .primary)
            }
            .width(min: 80, ideal: 100)

            TableColumn("Compressed") { node in
                if node.isDirectory {
                    Text("—").foregroundStyle(.secondary)
                } else if let compressed = node.compressedSize {
                    Text(Self.byteFormatter.string(fromByteCount: Int64(compressed)))
                        .monospacedDigit()
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
            .width(min: 80, ideal: 100)

            TableColumn("Modified") { node in
                if let date = node.modifiedDate {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .monospacedDigit()
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
            .width(min: 140, ideal: 170)
        } rows: {
            OutlineGroup(contents.rootNodes, children: \.children) { node in
                TableRow(node)
            }
        }
    }
}
