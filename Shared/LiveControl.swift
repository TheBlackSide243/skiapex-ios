import AppIntents
import Foundation

/// What the button of the Live Activity does. The app says how when it starts; in the extension,
/// which only draws the button, there is nothing to say: the intent runs in the app. This file
/// is in the app and in the extension.
enum LiveControl {
    @MainActor static var pause: (() -> Void)?
}

/// "Pausa" on the lock screen and in the Dynamic Island. It asks for the iPhone to be unlocked:
/// a touch through a pocket must not stop the recording of a day.
struct LivePauseIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Metti in pausa la giornata"
    static var isDiscoverable: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult {
        LiveControl.pause?()
        return .result()
    }
}
