import SwiftUI
import UIKit

/// Which way up the app may be shown. The camera screens are landscape,
/// because the scene is 24 m wide; everything else is portrait.
///
/// The camera screens allow one landscape direction only. The back camera's
/// sensor is upright with the phone's USB port on the right, so in that
/// direction a recorded frame, the preview and a calibration tap all share
/// one set of pixel coordinates and nothing has to be rotated.
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationMask: UIInterfaceOrientationMask = .portrait

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Self.orientationMask
    }
}

@MainActor
enum OrientationLock {
    /// The one direction the camera screens use.
    static let capture: UIInterfaceOrientationMask = .landscapeRight

    static func set(_ mask: UIInterfaceOrientationMask) {
        guard AppDelegate.orientationMask != mask else {
            return
        }
        AppDelegate.orientationMask = mask
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else {
                continue
            }
            windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
            for window in windowScene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
    }
}

private struct OrientationModifier: ViewModifier {
    let mask: UIInterfaceOrientationMask

    func body(content: Content) -> some View {
        content
            .onAppear {
                OrientationLock.set(mask)
            }
            .onChange(of: mask) { _, newValue in
                OrientationLock.set(newValue)
            }
            .onDisappear {
                OrientationLock.set(.portrait)
            }
    }
}

extension View {
    /// Holds the screen in one orientation while this view is shown, and
    /// returns to portrait when it goes away.
    func orientation(_ mask: UIInterfaceOrientationMask) -> some View {
        modifier(OrientationModifier(mask: mask))
    }
}
