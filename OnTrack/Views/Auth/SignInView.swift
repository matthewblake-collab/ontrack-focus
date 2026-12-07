import SwiftUI
import AuthenticationServices

struct SignInView: View {
    @State private var viewModel = AuthViewModel()
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var themeManager: ThemeManager
    @State private var showSignUp = false
    @FocusState private var focus: Field?

    private enum Field { case email, password }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground()

                // Scrolls only when the keyboard leaves too little room. Otherwise the brand
                // floats in the space above the form.
                GeometryReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            AuthBrandHeader(title: "OnTrack Focus", subtitle: "Consistency starts with OnTrack")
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
            .navigationDestination(isPresented: $showSignUp) {
                SignUpView()
            }
        }
    }

    private var form: some View {
        VStack(spacing: 12) {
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
                .textContentType(.password)
                .submitLabel(.go)
                .focused($focus, equals: .password)
                .onSubmit { signIn() }
                .authField()

            if let error = viewModel.errorMessage {
                AuthErrorText(message: error)
            }

            Button(action: signIn) {
                AuthPrimaryLabel(title: "Sign in", isLoading: viewModel.isLoading)
            }
            .buttonStyle(.pressable)
            .disabled(viewModel.isLoading)
            .padding(.top, 4)

            AuthDivider()

            SignInWithAppleButton(.signIn) { request in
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
                showSignUp = true
            } label: {
                AuthSwitchLabel(question: "Don't have an account?", action: "Sign up")
            }
            .buttonStyle(.pressable)
        }
    }

    private func signIn() {
        focus = nil
        Task {
            await viewModel.signIn(appState: appState)
        }
    }
}

// MARK: - Shared pieces for the sign-in and sign-up screens

enum AuthMetrics {
    static let controlHeight: CGFloat = 52
}

/// The brand mark over a title and one quiet line.
struct AuthBrandHeader: View {
    let title: String
    let subtitle: String
    var markSize: CGFloat = 84

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 28)
            AuroraBrandMark(size: markSize)
            Text(title)
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(Aurora.text)
                .padding(.top, 18)
            Text(subtitle)
                .font(.system(size: 16))
                .foregroundStyle(Aurora.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            Spacer(minLength: 28)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Mint pill, the one main action on the screen. Shows a spinner while working.
struct AuthPrimaryLabel: View {
    let title: String
    let isLoading: Bool

    var body: some View {
        ZStack {
            if isLoading {
                ProgressView().tint(Aurora.accentInk)
            } else {
                Text(title).font(.system(size: 17, weight: .semibold))
            }
        }
        .foregroundStyle(Aurora.accentInk)
        .frame(maxWidth: .infinity, minHeight: AuthMetrics.controlHeight)
        .background(Aurora.accent, in: Capsule())
    }
}

/// "or" between the email form and Sign in with Apple.
struct AuthDivider: View {
    var body: some View {
        HStack(spacing: 12) {
            Rectangle().fill(Aurora.glassStroke).frame(height: 1)
            Text("or")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Aurora.textSecondary)
            Rectangle().fill(Aurora.glassStroke).frame(height: 1)
        }
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }
}

/// Problem line under the fields, in the warning colour.
struct AuthErrorText: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Aurora.warn)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

/// "Don't have an account? Sign up": quiet question, mint action, full 44pt tap area.
struct AuthSwitchLabel: View {
    let question: String
    let action: String

    var body: some View {
        (Text(question + " ").foregroundStyle(Aurora.textSecondary)
            + Text(action).foregroundStyle(Aurora.accent).fontWeight(.semibold))
            .font(.system(size: 15))
            .frame(maxWidth: .infinity, minHeight: Aurora.tapTarget)
    }
}

extension View {
    /// Aurora text field at the taller sign-in height, with white typed text.
    func authField() -> some View {
        font(.system(size: 17))
            .foregroundStyle(Aurora.text)
            .frame(minHeight: AuthMetrics.controlHeight)
            .auroraField()
    }
}
