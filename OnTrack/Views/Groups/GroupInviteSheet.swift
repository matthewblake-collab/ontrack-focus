import SwiftUI
import Sentry

/// Opened by a group invite link or QR: shows which group the code is for and joins it in one tap.
struct GroupInviteSheet: View {
    let code: String
    /// Called after a successful join, so the caller can show the Social tab.
    var onJoined: () -> Void = {}

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    private enum Phase: Equatable {
        case loading
        case ready(name: String, description: String?, groupId: UUID)
        case alreadyIn(name: String)
        case notFound
        case failed(String)
    }

    @State private var phase: Phase = .loading
    @State private var isJoining = false

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "person.3.fill")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Aurora.text)
                .frame(width: 72, height: 72)
                .glass(radius: 36)
                .padding(.top, 28)

            content
                .frame(maxWidth: .infinity)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .presentationBackground { AuroraSheetBackground() }
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView()
                .tint(Aurora.text)
                .frame(height: 120)

        case let .ready(name, description, groupId):
            VStack(spacing: 8) {
                Text("You're invited to")
                    .scaledFont(size: 15)
                    .foregroundStyle(Aurora.textSecondary)
                Text(name)
                    .scaledFont(size: 26, weight: .bold)
                    .foregroundStyle(Aurora.text)
                    .multilineTextAlignment(.center)
                if let description, !description.isEmpty {
                    Text(description)
                        .scaledFont(size: 14)
                        .foregroundStyle(Aurora.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
            }
            Button {
                Task { await join(groupId: groupId) }
            } label: {
                ZStack {
                    Text("Join group").opacity(isJoining ? 0 : 1)
                    if isJoining { ProgressView().tint(Aurora.accentInk) }
                }
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(Aurora.accentInk)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Capsule().fill(Aurora.accent))
            }
            .buttonStyle(.pressable)
            .disabled(isJoining)
            .padding(.top, 8)
            Button("Not now") { dismiss() }
                .scaledFont(size: 15, weight: .medium)
                .foregroundStyle(Aurora.textSecondary)

        case let .alreadyIn(name):
            message(title: "You're already in \(name)", detail: nil)
            closeButton("Done")

        case .notFound:
            message(title: "This invite has expired",
                    detail: "No group uses this code any more. Ask your friend to send a fresh invite link.")
            closeButton("Close")

        case let .failed(text):
            message(title: "Couldn't join", detail: text)
            Button("Try again") { Task { await load() } }
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(Aurora.text)
                .frame(maxWidth: .infinity, minHeight: 48)
                .glass(radius: 24)
                .buttonStyle(.pressable)
            closeButton("Close")
        }
    }

    private func message(title: String, detail: String?) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .scaledFont(size: 22, weight: .bold)
                .foregroundStyle(Aurora.text)
                .multilineTextAlignment(.center)
            if let detail {
                Text(detail)
                    .scaledFont(size: 14)
                    .foregroundStyle(Aurora.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func closeButton(_ title: String) -> some View {
        Button(title) { dismiss() }
            .scaledFont(size: 16, weight: .semibold)
            .foregroundStyle(Aurora.text)
            .frame(maxWidth: .infinity, minHeight: 48)
            .glass(radius: 24)
            .buttonStyle(.pressable)
    }

    private func load() async {
        phase = .loading
        do {
            guard let group = try await GroupViewModel.lookUpGroup(code: code) else {
                phase = .notFound
                return
            }
            if await GroupViewModel.isMember(groupId: group.id) {
                phase = .alreadyIn(name: group.name)
            } else {
                phase = .ready(name: group.name, description: group.description, groupId: group.id)
            }
        } catch {
            phase = .failed(error.localizedDescription)
            SentrySDK.capture(error: error)
        }
    }

    private func join(groupId: UUID) async {
        guard let userId = appState.currentUser?.id else { return }
        isJoining = true
        defer { isJoining = false }
        do {
            try await GroupViewModel.join(groupId: groupId, userId: userId)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onJoined()
            dismiss()
        } catch {
            phase = .failed(error.localizedDescription)
            SentrySDK.capture(error: error)
        }
    }
}

#Preview {
    Color.clear
        .sheet(isPresented: .constant(true)) {
            GroupInviteSheet(code: "ABCD1234")
                .environmentObject(AppState())
        }
}
