import AppKit
import CrateLoomCore
import SwiftUI

/// Floating bottom Action Dock for the Unified File Browser canvas.
/// Surfaces high-frequency Archive and Local operations in a frosted capsule bar paired
/// with contextual Indigo primary pills, keeping the top bar minimal.
struct BrowserActionDock: View {
    enum Mode {
        case archive(
            contents: ArchiveContents,
            selection: Set<ArchiveEntry.ID>,
            previewableEntry: ArchiveEntry?,
            isBusy: Bool,
            onExtractAll: () -> Void,
            onExtractSelected: () -> Void,
            onPreview: (ArchiveEntry) -> Void,
            onTest: () -> Void,
            onAddFiles: () -> Void
        )
        case local(
            selectedItems: [LocalFileItem],
            selectedArchives: [LocalFileItem],
            isBusy: Bool,
            onCompress: () -> Void,
            onExtractHere: () -> Void,
            onExtractTo: () -> Void,
            onTestArchives: () -> Void,
            onConvertArchives: () -> Void
        )
    }

    let mode: Mode

    var body: some View {
        HStack(spacing: 10) {
            switch mode {
            case let .archive(
                contents,
                selection,
                previewableEntry,
                isBusy,
                onExtractAll,
                onExtractSelected,
                onPreview,
                onTest,
                onAddFiles
            ):
                archiveDockContent(
                    contents: contents,
                    selection: selection,
                    previewableEntry: previewableEntry,
                    isBusy: isBusy,
                    onExtractAll: onExtractAll,
                    onExtractSelected: onExtractSelected,
                    onPreview: onPreview,
                    onTest: onTest,
                    onAddFiles: onAddFiles
                )

            case let .local(
                selectedItems,
                selectedArchives,
                isBusy,
                onCompress,
                onExtractHere,
                onExtractTo,
                onTestArchives,
                onConvertArchives
            ):
                localDockContent(
                    selectedItems: selectedItems,
                    selectedArchives: selectedArchives,
                    isBusy: isBusy,
                    onCompress: onCompress,
                    onExtractHere: onExtractHere,
                    onExtractTo: onExtractTo,
                    onTestArchives: onTestArchives,
                    onConvertArchives: onConvertArchives
                )
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(CrateLoomTheme.canvasBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.actionDock)
    }

    // MARK: - Archive Mode Dock

    @ViewBuilder
    private func archiveDockContent(
        contents: ArchiveContents,
        selection: Set<ArchiveEntry.ID>,
        previewableEntry: ArchiveEntry?,
        isBusy: Bool,
        onExtractAll: @escaping () -> Void,
        onExtractSelected: @escaping () -> Void,
        onPreview: @escaping (ArchiveEntry) -> Void,
        onTest: @escaping () -> Void,
        onAddFiles: @escaping () -> Void
    ) -> some View {
        let isArchiveEmpty = contents.rootEntries.isEmpty

        frostedCapsuleGroup {
            DockActionButton(
                title: "Extract All",
                systemImage: "shippingbox.and.arrow.backward",
                keycap: "↩",
                help: "Smart Extraction of the entire Archive",
                accessibilityID: AccessibilityID.dockExtractAllButton,
                isDisabled: isBusy || isArchiveEmpty,
                action: onExtractAll
            )

            dockVerticalDivider

            DockActionButton(
                title: "Preview",
                systemImage: "eye",
                keycap: "␣",
                help: "Preview selected Entry with Quick Look (Space)",
                accessibilityID: AccessibilityID.dockPreviewButton,
                isDisabled: isBusy || previewableEntry == nil,
                action: {
                    if let previewableEntry {
                        onPreview(previewableEntry)
                    }
                }
            )

            dockVerticalDivider

            DockActionButton(
                title: "Test",
                systemImage: "checklist.checked",
                keycap: nil,
                help: "Run Archive Integrity Test",
                accessibilityID: AccessibilityID.dockTestButton,
                isDisabled: isBusy,
                action: onTest
            )
        }

        if !selection.isEmpty {
            Button(action: onExtractSelected) {
                Label("Extract Selected", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(CapsulePrimaryButtonStyle())
            .disabled(isBusy)
            .help("Extract only the selected Entries")
            .accessibilityIdentifier(AccessibilityID.dockExtractSelectedButton)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        } else if contents.isEditable && isArchiveEmpty {
            Button(action: onAddFiles) {
                Label("Add Files", systemImage: "doc.badge.plus")
            }
            .buttonStyle(CapsulePrimaryButtonStyle())
            .disabled(isBusy)
            .help("Add files or folders to this Editable Archive")
            .accessibilityIdentifier(AccessibilityID.dockAddFilesButton)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    // MARK: - Local Mode Dock

    @ViewBuilder
    private func localDockContent(
        selectedItems: [LocalFileItem],
        selectedArchives: [LocalFileItem],
        isBusy: Bool,
        onCompress: @escaping () -> Void,
        onExtractHere: @escaping () -> Void,
        onExtractTo: @escaping () -> Void,
        onTestArchives: @escaping () -> Void,
        onConvertArchives: @escaping () -> Void
    ) -> some View {
        let areAllSelectedArchives = !selectedItems.isEmpty && selectedArchives.count == selectedItems.count

        Button(action: onCompress) {
            Label("Compress…", systemImage: "plus.rectangle.on.folder")
        }
        .buttonStyle(CapsulePrimaryButtonStyle())
        .disabled(isBusy)
        .help(
            selectedItems.isEmpty
                ? String(localized: "Choose files or folders to compress")
                : String(localized: "Compress selected items into an Archive")
        )
        .accessibilityIdentifier(AccessibilityID.dockCompressButton)

        if areAllSelectedArchives {
            frostedCapsuleGroup {
                DockActionButton(
                    title: "Extract Here",
                    systemImage: "shippingbox.and.arrow.backward",
                    keycap: nil,
                    help: "Smart Extraction of selected Archive(s) in current folder",
                    accessibilityID: AccessibilityID.dockExtractHereButton,
                    isDisabled: isBusy,
                    action: onExtractHere
                )

                dockVerticalDivider

                DockActionButton(
                    title: "Extract to…",
                    systemImage: "folder",
                    keycap: nil,
                    help: "Extract selected Archive(s) to a chosen destination",
                    accessibilityID: AccessibilityID.dockExtractToButton,
                    isDisabled: isBusy,
                    action: onExtractTo
                )

                dockVerticalDivider

                DockActionButton(
                    title: "Test",
                    systemImage: "checklist.checked",
                    keycap: nil,
                    help: "Run Archive Integrity Test on selected Archive(s)",
                    accessibilityID: AccessibilityID.dockTestButton,
                    isDisabled: isBusy,
                    action: onTestArchives
                )

                dockVerticalDivider

                DockActionButton(
                    title: "Convert…",
                    systemImage: "arrow.triangle.2.circlepath",
                    keycap: nil,
                    help: "Convert selected Archive(s) to another format",
                    accessibilityID: AccessibilityID.dockConvertButton,
                    isDisabled: isBusy,
                    action: onConvertArchives
                )
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    // MARK: - Building Blocks

    private func frostedCapsuleGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 2) {
            content()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    Capsule(style: .continuous)
                        .fill(CrateLoomTheme.floatingDockSurface.opacity(0.65))
                )
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(CrateLoomTheme.cardBorder, lineWidth: 0.75)
        )
        .shadow(color: CrateLoomTheme.floatingShadowColor, radius: 10, x: 0, y: 3)
    }

    private var dockVerticalDivider: some View {
        Rectangle()
            .fill(CrateLoomTheme.dividerHairline)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 2)
            .accessibilityHidden(true)
    }
}

private struct DockActionButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    let keycap: String?
    let help: LocalizedStringKey
    let accessibilityID: String
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.medium))
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if let keycap {
                    ShortcutKeycapBadge(keycap)
                }
            }
            .foregroundStyle(isDisabled ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(isHovered && !isDisabled ? CrateLoomTheme.subtleSurface : Color.clear)
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(help)
        .accessibilityLabel(title)
        .accessibilityIdentifier(accessibilityID)
    }
}
