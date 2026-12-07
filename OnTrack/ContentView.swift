//
//  ContentView.swift
//  OnTrack
//
//  Created by Matthew blake on 16/3/2026.
//

import SwiftUI

struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @State private var authViewModel = AuthViewModel()
    @State private var isLaunching = true
    @State private var isLocked = false
    @State private var isUnlocking = false
    @State private var showBiometricEnrollment = false

    var body: some View {
        Group {
            if isLaunching {
                LaunchScreenView(onComplete: {
                    // Fade into the app: the launch screen and what follows share one backdrop.
                    withAnimation(.easeOut(duration: 0.3)) { isLaunching = false }
                    lockIfEnabled()
                })
            } else if isLocked {
                // Stays up until Face ID, Touch ID or the phone passcode passes.
                AppLockView(
                    biometricType: BiometricAuthManager.shared.biometricType,
                    isUnlocking: isUnlocking,
                    onUnlock: { Task { await unlock() } },
                    onUsePassword: {
                        Task {
                            await authViewModel.signOutFromLock(appState: appState)
                            isLocked = false
                        }
                    }
                )
            } else if appState.currentUser != nil {
                if appState.hasCompletedOnboarding {
                    MainTabView()
                } else {
                    OnboardingView()
                }
            } else {
                SignInView()
            }
        }
        .sheet(isPresented: $showBiometricEnrollment) {
            BiometricEnrollmentSheet(
                biometricType: BiometricAuthManager.shared.biometricType,
                onEnable: {
                    authViewModel.enableBiometric()
                    showBiometricEnrollment = false
                },
                onSkip: {
                    showBiometricEnrollment = false
                }
            )
            .presentationDetents([.height(280)])
            .presentationDragIndicator(.visible)
        }
        .onReceive(NotificationCenter.default.publisher(for: .biometricEnrollmentNeeded)) { _ in
            let alreadyShown = UserDefaults.standard.bool(forKey: "biometric_prompt_shown")
            let bio = BiometricAuthManager.shared
            guard bio.isBiometricAvailable, !bio.isEnabled, !alreadyShown else { return }
            UserDefaults.standard.set(true, forKey: "biometric_prompt_shown")
            showBiometricEnrollment = true
        }
    }

    /// Runs once the launch screen finishes, by which time AppState has checked the session.
    /// Locks only when someone is signed in: there is nothing to protect on the sign-in screen.
    private func lockIfEnabled() {
        let bio = BiometricAuthManager.shared
        bio.purgeLegacyCredentials()
        guard bio.isEnabled, bio.canAuthenticate, appState.currentUser != nil else { return }
        isLocked = true
        Task { await unlock() }
    }

    private func unlock() async {
        guard !isUnlocking else { return }
        isUnlocking = true
        if await BiometricAuthManager.shared.authenticate() {
            isLocked = false
        }
        isUnlocking = false
    }
}

// MARK: - App Lock

/// Shown on launch when the Face ID lock is on. The system prompt appears over it; the
/// buttons are for a failed or cancelled prompt.
struct AppLockView: View {
    let biometricType: String
    let isUnlocking: Bool
    let onUnlock: () -> Void
    let onUsePassword: () -> Void

    var body: some View {
        ZStack {
            AuroraBackground()

            VStack(spacing: 24) {
                Image(systemName: "lock.fill")
                    .font(.largeTitle)
                    .foregroundStyle(Aurora.accent)
                    .accessibilityHidden(true)

                VStack(spacing: 6) {
                    Text("OnTrack is locked")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Aurora.text)
                    Text("Unlock to see your day.")
                        .font(.subheadline)
                        .foregroundStyle(Aurora.textSecondary)
                }

                VStack(spacing: 14) {
                    Button(action: onUnlock) {
                        Text("Unlock with \(biometricType)")
                            .font(.headline)
                            .foregroundStyle(Aurora.accentInk)
                            .frame(maxWidth: .infinity)
                            .padding(14)
                            .background(Aurora.accent)
                            .clipShape(RoundedRectangle(cornerRadius: Aurora.radiusTile))
                    }
                    .buttonStyle(.pressable)
                    .disabled(isUnlocking)

                    Button("Sign in with password instead", action: onUsePassword)
                        .font(.subheadline)
                        .foregroundStyle(Aurora.textSecondary)
                        .frame(minHeight: Aurora.tapTarget)
                        .buttonStyle(.pressable)
                        .disabled(isUnlocking)
                }
                .padding(.horizontal, 32)
            }
        }
    }
}

// MARK: - Biometric Enrollment Sheet

struct BiometricEnrollmentSheet: View {
    let biometricType: String
    let onEnable: () -> Void
    let onSkip: () -> Void

    private let background    = Aurora.base
    private let gradientStart = Aurora.accent
    private let gradientEnd   = Aurora.glowDeep

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: biometricType == "Face ID" ? "faceid" : "touchid")
                .font(.system(size: 48))
                .foregroundStyle(
                    LinearGradient(colors: [gradientStart, gradientEnd],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .padding(.top, 8)

            VStack(spacing: 6) {
                Text("Enable \(biometricType)?")
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)

                Text("Open OnTrack with \(biometricType). Your password is never stored.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 10) {
                Button(action: onEnable) {
                    Text("Enable \(biometricType)")
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .background(
                            LinearGradient(colors: [gradientStart, gradientEnd],
                                           startPoint: .leading, endPoint: .trailing)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                Button("Not Now", action: onSkip)
                    .foregroundStyle(.white.opacity(0.5))
                    .font(.subheadline)
            }
            .padding(.horizontal, 24)
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background.ignoresSafeArea())
    }
}
