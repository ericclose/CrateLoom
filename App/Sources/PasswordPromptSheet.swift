import CrateLoomCore
import CrateLoomUI
import SwiftUI

struct PasswordPromptState: Identifiable {
    let id: UUID
    let archiveURL: URL
    var errorMessage: String?

    init(id: UUID = UUID(), archiveURL: URL, errorMessage: String? = nil) {
        self.id = id
        self.archiveURL = archiveURL
        self.errorMessage = errorMessage
    }
}

struct PasswordPromptSheet: View {
    let state: PasswordPromptState
    let isSubmitting: Bool
    let onCancel: () -> Void
    let onSubmit: (String) -> Void

    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: CrateLoomTheme.sectionSpacing) {
            ModernWindowHeader(
                icon: "lock.shield.fill",
                title: String(localized: "Password Required"),
                subtitle: state.archiveURL.lastPathComponent
            )

            ModernCard {
                VStack(alignment: .leading, spacing: 10) {
                    SecureField("Enter archive password", text: $password)
                        .textFieldStyle(.roundedBorder)
                        .disabled(isSubmitting)
                        .onSubmit {
                            submitIfReady()
                        }

                    if let errorMessage = state.errorMessage {
                        ModernAlertBanner(message: errorMessage)
                    }

                    Text("Password is kept only in memory for this Archive Session and cleared when closed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", role: .cancel) {
                    onCancel()
                }
                .buttonStyle(CapsuleSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(isSubmitting)

                Button("Unlock") {
                    submitIfReady()
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(isSubmitting || password.isEmpty)
            }
        }
        .padding(CrateLoomTheme.windowPadding)
        .frame(width: 420)
        .background(CrateLoomTheme.canvasBackground)
        .interactiveDismissDisabled(isSubmitting)
    }

    private func submitIfReady() {
        guard !isSubmitting, !password.isEmpty else { return }
        onSubmit(password)
    }
}
