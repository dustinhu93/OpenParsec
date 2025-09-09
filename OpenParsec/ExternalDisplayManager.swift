import SwiftUI
import Combine

class ExternalDisplayManager: ObservableObject {
	@Published var isExternalDisplayConnected = false
	@Published var externalDisplayBounds: CGRect = .zero
	
	private var externalWindow: UIWindow?
	private var hostingController: UIHostingController<ExternalDisplayView>?
	
	init() {
		setupNotifications()
		checkForExistingDisplays()
	}
	
	private func setupNotifications() {
		// Listen for scene connection/disconnection (iOS 13+)
		NotificationCenter.default.addObserver(
			forName: UIScene.didActivateNotification,
			object: nil,
			queue: .main
		) { [weak self] notification in
			if let scene = notification.object as? UIWindowScene,
			   scene.screen != UIScreen.main {
				self?.handleExternalSceneConnect(scene)
			}
		}
		
		NotificationCenter.default.addObserver(
			forName: UIScene.didDisconnectNotification,
			object: nil,
			queue: .main
		) { [weak self] notification in
			if let scene = notification.object as? UIWindowScene,
			   scene.screen != UIScreen.main {
				self?.handleExternalSceneDisconnect()
			}
		}
		
		// Fallback for older iOS versions (though OpenParsec targets iOS 14+)
		NotificationCenter.default.addObserver(
			forName: UIScreen.didConnectNotification,
			object: nil,
			queue: .main
		) { [weak self] notification in
			self?.checkForExistingDisplays()
		}
		
		NotificationCenter.default.addObserver(
			forName: UIScreen.didDisconnectNotification,
			object: nil,
			queue: .main
		) { [weak self] notification in
			self?.hideExternalDisplay()
		}
	}
	
	private func checkForExistingDisplays() {
		// Check for existing external scenes
		if let windowScene = UIApplication.shared.connectedScenes
			.compactMap({ $0 as? UIWindowScene })
			.first(where: { $0.screen != UIScreen.main }) {
			handleExternalSceneConnect(windowScene)
		}
	}
	
	private func handleExternalSceneConnect(_ windowScene: UIWindowScene) {
		DispatchQueue.main.async { [weak self] in
			self?.setupExternalDisplay(windowScene: windowScene)
		}
	}
	
	private func handleExternalSceneDisconnect() {
		DispatchQueue.main.async { [weak self] in
			self?.hideExternalDisplay()
		}
	}
	
	private func setupExternalDisplay(windowScene: UIWindowScene) {
		isExternalDisplayConnected = true
		externalDisplayBounds = windowScene.screen.bounds
		
		let externalView = ExternalDisplayView()
		hostingController = UIHostingController(rootView: externalView)
		
		// Create window with the external scene
		externalWindow = UIWindow(windowScene: windowScene)
		externalWindow?.rootViewController = hostingController
		externalWindow?.isHidden = false
		externalWindow?.makeKeyAndVisible()
		
		configureExternalDisplayResolution(screen: windowScene.screen)
	}
	public func configureExternalDisplayResolution(screen: UIScreen) {
		let bounds = screen.bounds
		let scale = screen.scale
		let nativeScale = screen.nativeScale
		
		print("External Display - Bounds: \(bounds), Scale: \(scale), Native Scale: \(nativeScale)")
		
		// Update ParsecResolution for external display
		DispatchQueue.main.async {
			// Add external display resolution to available resolutions
			let externalResolution = ParsecResolution.resolutions.first { res in
				res.desc == "External Display"
			}
			
			if externalResolution == nil {
				// Create new resolution entry for external display
				let newResolution = ParsecResolution(
					width: Int(bounds.width * nativeScale),
					height: Int(bounds.height * nativeScale),
					desc: "External Display (\(Int(bounds.width))x\(Int(bounds.height)))"
				)
				// Insert at index 2 (after Host and Client resolution)
				ParsecResolution.resolutions.insert(newResolution, at: 2)
			}
		}
	}
	
	private func hideExternalDisplay() {
		isExternalDisplayConnected = false
		externalWindow?.isHidden = true
		externalWindow = nil
		hostingController = nil
	}
	
	func updateVideoStream(_ parsecViewController: ParsecViewController?) {
		guard let hostingController = hostingController else { return }
		
		DispatchQueue.main.async {
			hostingController.rootView = ExternalDisplayView(parsecViewController: parsecViewController)
		}
	}
	
	
}
