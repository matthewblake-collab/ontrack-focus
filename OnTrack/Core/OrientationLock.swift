import UIKit

/// The app is portrait only on iPhone, except screens that ask for more (the heart rate
/// screen turns sideways for a training display). iPad keeps every orientation.
/// Read by `AppDelegate.application(_:supportedInterfaceOrientationsFor:)`.
enum OrientationLock {
    private static var phoneMask: UIInterfaceOrientationMask = .portrait

    static var mask: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : phoneMask
    }

    /// Sets what the phone may turn to and, if given, turns it now. Turning works even
    /// with the phone's rotation lock on, so a button can put the screen sideways.
    static func set(_ newMask: UIInterfaceOrientationMask, rotateTo target: UIInterfaceOrientationMask? = nil) {
        phoneMask = newMask
        guard UIDevice.current.userInterfaceIdiom != .pad else { return }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            if let target {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { _ in }
            }
        }
    }
}
