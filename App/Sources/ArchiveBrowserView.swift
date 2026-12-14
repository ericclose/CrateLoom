import CrateLoomCore
import SwiftUI

struct ArchiveBrowserView: View {
    @Bindable var viewModel: ArchiveBrowserViewModel
    @State private var selection: ArchiveEntry.ID?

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
                    if !contents.isEditable {
                        Label("Read-Only", systemImage: "lock.fill")
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                            .help("Read-Only Archive: browsing and extraction only")
                    }

                    Text(contents.format.rawValue.uppercased())
                        .font(.caption.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())

                    if contents.format == .zip {
                        Picker("Encoding", selection: Binding(
                            get: { viewModel.selectedEncoding },
                            set: { newEncoding in
                                Task {
                                    await viewModel.reload(with: newEncoding)
                                }
                            }
                        )) {
                            ForEach(FilenameEncoding.allCases) { encoding in
                                Text(encoding.displayName).tag(encoding)
                            }
                        }
                        .pickerStyle(.menu)
                        .help("Filename encoding for legacy ZIP archives")
                    }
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
            Text("Open a .zip, .7z, .tar.*, or .rar Archive to browse its Entries.")
        } actions: {
            Button("Open Archive…") {
                viewModel.presentOpenPanel()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func archiveTable(_ contents: ArchiveContents) -> some View {
        Table(of: ArchiveEntry.self, selection: $selection) {
            TableColumn("Name") { entry in
                Label(
                    entry.name,
                    systemImage: entry.isDirectory ? "folder.fill" : "doc"
                )
            }
            .width(min: 240, ideal: 340)

            TableColumn("Size") { entry in
                Text(entry.isDirectory ? "—" : Self.byteFormatter.string(fromByteCount: Int64(entry.uncompressedSize)))
                    .monospacedDigit()
                    .foregroundStyle(entry.isDirectory ? .secondary : .primary)
            }
            .width(min: 80, ideal: 100)

            TableColumn("Compressed") { entry in
                if entry.isDirectory {
                    Text("—").foregroundStyle(.secondary)
                } else if let compressed = entry.compressedSize {
                    Text(Self.byteFormatter.string(fromByteCount: Int64(compressed)))
                        .monospacedDigit()
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
            .width(min: 80, ideal: 100)

            TableColumn("Modified") { entry in
                if let date = entry.modifiedDate {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .monospacedDigit()
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
            .width(min: 140, ideal: 170)
        } rows: {
            OutlineGroup(contents.rootEntries, children: \.children) { entry in
                TableRow(entry)
            }
        }
    }
}
