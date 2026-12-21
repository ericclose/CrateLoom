import CrateLoomCore
import SwiftUI

/// Floating bottom Action Dock for the Unified File Browser canvas.
/// Surfaces high-frequency Archive and Local operations in a frosted capsule bar paired
/// with contextual Indigo primary pills, keeping the top bar minimal.
struct BrowserActionDock: View {
    struct ArchiveConfiguration {
        let isArchiveEmpty: Bool
        let isEditable: Bool
        let hasSelection: Bool
        let previewableEntry: ArchiveEntry?
        let isBusy: Bool
        let onExtractAll: () -> Void
        let onExtractSelected: () -> Void
        let onPreview: (ArchiveEntry) -> Void
        let onTest: () -> Void
        let onAddFiles: () -> Void
    }

    struct LocalConfiguration {
        let hasSelection: Bool
        let areAllSelectedArchives: Bool
        let isBusy: Bool
        let onCompress: () -> Void
        let onExtractHere: () -> Void
        let onExtractTo: () -> Void
        let onTestArchives: () -> Void
        let onConvertArchives: () -> Void
    }

    enum Mode {
        case archive(ArchiveConfiguration)
        case local(LocalConfiguration)

        var transitionStateKey: String {
            switch self {
            case .archive(let config):
                return "archive-\(config.hasSelection)-\(config.isEditable && config.isArchiveEmpty)"
            case .local(let config):
                return "local-\(config.areAllSelectedArchives)"
            }
        }
    }

    let mode: Mode

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                switch mode {
                case .archive(let config):
                    archiveDockContent(config)
                case .local(let config):
                    localDockContent(config)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .animation(.easeInOut(duration: 0.16), value: mode.transitionStateKey)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CrateLoomTheme.canvasBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.actionDock)
    }

    // MARK: - Archive Mode Dock

    @ViewBuilder
    private func archiveDockContent(_ config: ArchiveConfiguration) -> some View {
        frostedCapsuleGroup {
            DockActionButton(
                title: "Extract All",
                systemImage: "shippingbox.and.arrow.backward",
                keycap: "↩",
                help: "Smart Extraction of the entire Archive (Return)",
                accessibilityID: AccessibilityID.dockExtractAllButton,
                isDisabled: config.isBusy || config.isArchiveEmpty,
                action: config.onExtractAll
            )

            dockVerticalDivider

            DockActionButton(
                title: "Preview",
                systemImage: "eye",
                keycap: "␣",
                help: "Preview selected Entry with Quick Look (Space)",
                accessibilityID: AccessibilityID.dockPreviewButton,
                isDisabled: config.isBusy || config.previewableEntry == nil,
                action: {
                    if let previewableEntry = config.previewableEntry {
                        config.onPreview(previewableEntry)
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
                isDisabled: config.isBusy,
                action: config.onTest
            )
        }

        if config.hasSelection {
            Button(action: config.onExtractSelected) {
                Label("Extract Selected", systemImage: "square.and.arrow.up")
                    .lineLimit(1)
            }
            .buttonStyle(CapsulePrimaryButtonStyle())
            .fixedSize(horizontal: true, vertical: false)
            .disabled(config.isBusy)
            .help("Extract only the selected Entries")
            .accessibilityIdentifier(AccessibilityID.dockExtractSelectedButton)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        } else if config.isEditable && config.isArchiveEmpty {
            Button(action: config.onAddFiles) {
                Label("Add Files", systemImage: "doc.badge.plus")
                    .lineLimit(1)
            }
            .buttonStyle(CapsulePrimaryButtonStyle())
            .fixedSize(horizontal: true, vertical: false)
            .disabled(config.isBusy)
            .help("Add files or folders to this Editable Archive")
            .accessibilityIdentifier(AccessibilityID.dockAddFilesButton)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    // MARK: - Local Mode Dock

    @ViewBuilder
    private func localDockContent(_ config: LocalConfiguration) -> some View {
        Button(action: config.onCompress) {
            Label("Compress…", systemImage: "plus.rectangle.on.folder")
                .lineLimit(1)
        }
        .buttonStyle(CapsulePrimaryButtonStyle())
        .fixedSize(horizontal: true, vertical: false)
        .disabled(config.isBusy)
        .help(
            config.hasSelection
                ? String(localized: "Compress selected items into an Archive")
                : String(localized: "Choose files or folders to compress")
        )
        .accessibilityIdentifier(AccessibilityID.dockCompressButton)

        if config.areAllSelectedArchives {
            frostedCapsuleGroup {
                DockActionButton(
                    title: "Extract Here",
                    systemImage: "shippingbox.and.arrow.backward",
                    keycap: nil,
                    help: "Smart Extraction of selected Archive(s) in current folder",
                    accessibilityID: AccessibilityID.dockExtractHereButton,
                    isDisabled: config.isBusy,
                    action: config.onExtractHere
                )

                dockVerticalDivider

                DockActionButton(
                    title: "Extract to…",
                    systemImage: "folder",
                    keycap: nil,
                    help: "Extract selected Archive(s) to a chosen destination",
                    accessibilityID: AccessibilityID.dockExtractToButton,
                    isDisabled: config.isBusy,
                    action: config.onExtractTo
                )

                dockVerticalDivider

                DockActionButton(
                    title: "Test",
                    systemImage: "checklist.checked",
                    keycap: nil,
                    help: "Run Archive Integrity Test on selected Archive(s)",
                    accessibilityID: AccessibilityID.dockTestButton,
                    isDisabled: config.isBusy,
                    action: config.onTestArchives
                )

                dockVerticalDivider

                DockActionButton(
                    title: "Convert…",
                    systemImage: "arrow.triangle.2.circlepath",
                    keycap: nil,
                    help: "Convert selected Archive(s) to another format",
                    accessibilityID: AccessibilityID.dockConvertButton,
                    isDisabled: config.isBusy,
                    action: config.onConvertArchives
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
        .fixedSize(horizontal: true, vertical: false)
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
                        .opacity(isDisabled ? 0.45 : 1.0)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(DockPillButtonStyle())
        .fixedSize(horizontal: true, vertical: false)
        .disabled(isDisabled)
        .help(help)
        .accessibilityLabel(title)
        .accessibilityIdentifier(accessibilityID)
    }
}

private struct DockPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isEnabled
                            ? (configuration.isPressed
                                ? CrateLoomTheme.subtleSurface
                                : (isHovered ? CrateLoomTheme.subtleSurface.opacity(0.85) : Color.clear))
                            : Color.clear
                    )
            )
            .contentShape(Capsule(style: .continuous))
            .scaleEffect(configuration.isPressed && isEnabled ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}
