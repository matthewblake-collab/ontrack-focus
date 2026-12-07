import Foundation
import LocalAuthentication
import Security

/// Face ID / Touch ID app lock.
///
/// The lock sits in front of the saved Supabase session. No password is stored:
/// the session lives in the Supabase SDK's own Keychain entry, and unlocking only
/// decides whether the app shows it.
@MainActor
final class BiometricAuthManager {
    static let shared = BiometricAuthManager()
    private init() {}

    /// Keychain entry that versions up to 1.6.1 used for the email and password.
    private let legacyService = "com.blakeMatt.OnTrack"
    private let legacyAccount = "userCredentials"

    /// True when Face ID or Touch ID is set up. Gates the one-time "Enable Face ID?" prompt.
    var isBiometricAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// True when the phone can prove who is holding it (Face ID, Touch ID or the passcode).
    /// The lock is skipped when this is false, so nobody can be shut out of their own app.
    var canAuthenticate: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    var biometricType: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID:  return "Face ID"
        case .touchID: return "Touch ID"
        default:       return "Biometrics"
        }
    }

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "biometric_auth_enabled") }
        set { UserDefaults.standard.set(newValue, forKey: "biometric_auth_enabled") }
    }

    /// Asks for Face ID or Touch ID, falling back to the phone passcode after failed tries.
    func authenticate() async -> Bool {
        let context = LAContext()
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Unlock OnTrack"
            ) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }

    /// Deletes the email and password that versions up to 1.6.1 kept in the Keychain.
    /// Safe to call on every launch; it does nothing once the entry is gone.
    func purgeLegacyCredentials() {
        let query: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrService as String: legacyService,
            kSecAttrAccount as String: legacyAccount
        ]
        SecItemDelete(query as CFDictionary)
    }
}
