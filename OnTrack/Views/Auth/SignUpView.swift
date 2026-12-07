import SwiftUI
import AuthenticationServices

struct SignUpView: View {
    @State private var viewModel = AuthViewModel()
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?

    private enum Field { case name, email, password }

    var body: some View {
        ZStack {
            AuroraBackground()

            // Same frame as the sign-in screen: brand above, form below, scrolls for the keyboard.
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        AuthBrandHeader(title: "Create account",
                                        subtitle: "Join OnTrack and stay on top of your sessions",
                                        markSize: 64)
                            .frame(maxHeight: .infinity)
                        form
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                    .frame(minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .navigationBarBackButtonHidden(true)
    }

    private var form: some View {
        VStack(spacing: 12) {
            TextField("", text: $viewModel.displayName,
                      prompt: Text("Display name").foregroundStyle(Aurora.textSecondary))
                .textContentType(.name)
                .submitLabel(.next)
                .focused($focus, equals: .name)
                .onSubmit { focus = .email }
                .authField()

            TextField("", text: $viewModel.email,
                      prompt: Text("Email").foregroundStyle(Aurora.textSecondary))
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($focus, equals: .email)
                .onSubmit { focus = .password }
                .authField()

            SecureField("", text: $viewModel.password,
                        prompt: Text("Password").foregroundStyle(Aurora.textSecondary))
                .textContentType(.newPassword)
                .submitLabel(.go)
                .focused($focus, equals: .password)
                .onSubmit { signUp() }
                .authField()

            if let error = viewModel.errorMessage {
                AuthErrorText(message: error)
            }

            Button(action: signUp) {
                AuthPrimaryLabel(title: "Create account", isLoading: viewModel.isLoading)
            }
            .buttonStyle(.pressable)
            .disabled(viewModel.isLoading)
            .padding(.top, 4)

            AuthDivider()

            SignInWithAppleButton(.signUp) { request in
                request.requestedScopes = [.fullName, .email]
                request.nonce = viewModel.prepareAppleSignIn()
            } onCompletion: { result in
                Task {
                    await viewModel.signInWithApple(result: result, appState: appState)
                }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(height: AuthMetrics.controlHeight)
            .clipShape(Capsule())
            .disabled(viewModel.isLoading)

            Button {
                dismiss()
            } label: {
                AuthSwitchLabel(question: "Already have an account?", action: "Sign in")
            }
            .buttonStyle(.pressable)
        }
    }

    private func signUp() {
        focus = nil
        Task {
            await viewModel.signUp(appState: appState)
        }
    }
}
