import SwiftUI

/// Join a group by code. Most people arrive by tapping an invite link instead; this is the fallback
/// for a link that didn't open the app: paste it, scan the group's QR, or type the 8-letter code.
struct JoinGroupView: View {
    @Bindable var viewModel: GroupViewModel
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @State private var showScanner = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PasteButton(payloadType: String.self) { strings in
                        guard let text = strings.first else { return }
                        Task { @MainActor in useCode(from: text) }
                    }
                    .buttonBorderShape(.capsule)
                    .tint(Aurora.text)
                    .frame(maxWidth: .infinity)

                    Button {
                        showScanner = true
                    } label: {
                        AuroraRowLabel(title: "Scan the group's QR code", systemImage: "qrcode.viewfinder")
                    }
                } header: {
                    Text("Got an invite link?")
                } footer: {
                    Text("Paste the whole message or link your friend sent. Just the code works too.")
                }

                Section("Or type the invite code") {
                    TextField("e.g. ABCD1234", text: $viewModel.inviteCodeInput)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.join)
                        .onSubmit { Task { await join() } }
                }

                if let error = viewModel.errorMessage {
                    Section {
                        Text(error)
                            .foregroundStyle(Aurora.danger)
                            .font(.caption)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AuroraBackground())
            .navigationTitle("Join Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Join") { Task { await join() } }
                        .disabled(viewModel.inviteCodeInput.isEmpty || viewModel.isLoading)
                }
            }
            .sheet(isPresented: $showScanner) {
                QRScannerSheet(prompt: "Point camera at the group's invite QR") { scanned in
                    useCode(from: scanned)
                }
            }
        }
    }

    /// A pasted or scanned invite joins straight away; anything unreadable lands in the field to fix.
    private func useCode(from text: String) {
        if let code = GroupInviteLink.code(fromText: text) {
            viewModel.inviteCodeInput = code
            Task { await join() }
        } else {
            viewModel.inviteCodeInput = text.trimmingCharacters(in: .whitespacesAndNewlines)
            viewModel.errorMessage = "That doesn't look like a group invite. Check the link or code and try again."
        }
    }

    private func join() async {
        guard let userId = appState.currentUser?.id, !viewModel.isLoading else { return }
        await viewModel.joinGroup(userId: userId)
        if viewModel.errorMessage == nil {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        }
    }
}
