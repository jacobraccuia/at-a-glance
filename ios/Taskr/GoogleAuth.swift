import GoogleSignIn
import UIKit

enum GoogleAuth {
    static func configure() {
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(
            clientID: Branding.googleClientID,
            serverClientID: Branding.googleServerClientID
        )
    }

    /// Nil when the person closes the Google sheet.
    static func signIn() async throws -> String? {
        configure()
        guard let presenter = topViewController() else {
            throw APIError.message("Could not open Google sign-in.")
        }
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
            guard let token = result.user.idToken?.tokenString else {
                throw APIError.message("Google did not return a sign-in token.")
            }
            return token
        } catch {
            if (error as NSError).code == GIDSignInError.canceled.rawValue { return nil }
            throw error
        }
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var controller = scene?.keyWindow?.rootViewController ?? scene?.windows.first?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}
