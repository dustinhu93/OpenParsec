import UIKit

class ExternalDisplaySceneDelegate: UIResponder, UIWindowSceneDelegate {

	var window: UIWindow?

	func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
		guard let windowScene = scene as? UIWindowScene else { return }
		if #available(iOS 16, *) {
			guard session.role == .windowExternalDisplayNonInteractive else { return }
		} else {
			guard windowScene.screen != UIScreen.main else { return }
		}

		// Determine windowed state inline from the main scene rather than trusting
		// ExternalDisplayManager.isWindowed, which may not be initialised yet when this
		// runs before sceneDidBecomeActive fires for the main scene.
		let mainWindowedMode: Bool
		if let mainScene = UIApplication.shared.connectedScenes
			.compactMap({ $0 as? UIWindowScene })
			.first(where: { $0.session.role == .windowApplication }) {
			mainWindowedMode = !ExternalDisplayManager.isSceneFullScreen(mainScene)
		} else {
			mainWindowedMode = ExternalDisplayManager.shared.isWindowed
		}

		// In windowed mode (Stage Manager, Split View, etc.) the external display is managed
		// by the system. Don't create our own window — leave the external display alone.
		guard !mainWindowedMode else { return }

		// Full-screen mode: create the window immediately so the stream appears as fast as
		// possible. Storing self.window gives iOS a strong reference to the authoritative
		// window for this scene. ExternalDisplayManager owns the UIHostingController and
		// streaming state; the guard inside connectExternalScene prevents double-setup when
		// didActivateNotification fires afterward.
		self.window = ExternalDisplayManager.shared.connectExternalScene(windowScene)
	}

	func sceneDidDisconnect(_ scene: UIScene) {
	}
}
