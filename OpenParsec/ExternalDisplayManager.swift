import SwiftUI
import Combine

class ExternalDisplayManager: ObservableObject {
	@Published var isExternalDisplayConnected = false
	@Published var externalDisplayBounds: CGRect = .zero
	
	private var externalWindow: UIWindow?
	private var hostingController: UIHostingController<ExternalDisplayView>?
	// Weak reference to the active session's VC so we can restore the stream on hot-plug.
	private weak var activeParsecVC: ParsecViewController?
	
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
		// Guard against double-setup if the window is already configured for this scene.
		if let existing = externalWindow, existing.windowScene === windowScene {
			return
		}

		isExternalDisplayConnected = true
		externalDisplayBounds = windowScene.screen.bounds

		// Reuse the existing hostingController if one is alive (hot-replug case).
		// Creating a new UIHostingController always creates a new ExternalDisplayViewController
		// with a new GL context, which conflicts with the still-running session.
		if hostingController == nil {
			let externalView = ExternalDisplayView(parsecViewController: activeParsecVC)
			hostingController = UIHostingController(rootView: externalView)
		} else {
			// Update the view so SwiftUI can pass the current activeParsecVC through
			// updateUIViewController, which calls update(mainParsecVC:) on the existing VC.
			hostingController?.rootView = ExternalDisplayView(parsecViewController: activeParsecVC)
		}

		// Create window with the external scene
		externalWindow = UIWindow(windowScene: windowScene)
		externalWindow?.rootViewController = hostingController
		externalWindow?.isHidden = false
		externalWindow?.makeKeyAndVisible()

		configureExternalDisplayResolution(screen: windowScene.screen)

		// When reusing an existing hostingController on replug, the ExternalDisplayViewController
		// may not receive viewDidAppear (SwiftUI doesn't always forward appearance callbacks to
		// child VCs on window re-parenting). Post the active notification here so the GL renderer
		// knows to stop rendering on the internal display and hand off to the external one.
		NotificationCenter.default.post(name: Notification.Name("ExternalDisplayDidBecomeActive"), object: nil)
	}
	public func configureExternalDisplayResolution(screen: UIScreen) {
		let bounds = screen.bounds
		let scale = screen.scale
		let nativeScale = screen.nativeScale

		print("External Display - Bounds: \(bounds), Scale: \(scale), Native Scale: \(nativeScale)")

		DispatchQueue.main.async {
			// Remove any stale external display entry first, then insert a fresh one.
			ParsecResolution.resolutions.removeAll { $0.desc.hasPrefix("External Display") }
			let newResolution = ParsecResolution(
				width: Int(bounds.width * nativeScale),
				height: Int(bounds.height * nativeScale),
				desc: "External Display (\(Int(bounds.width))x\(Int(bounds.height)))"
			)
			ParsecResolution.resolutions.insert(newResolution, at: 2)
		}
	}
	
	private func hideExternalDisplay() {
		isExternalDisplayConnected = false
		// Hide and release the external window, but keep hostingController alive.
		// On a hot-unplug the ExternalDisplayViewController (and its GL context) should
		// survive so it can be reattached to a new window on re-plug without recreating
		// the GL context and causing a crash.
		externalWindow?.isHidden = true
		externalWindow = nil
		ParsecResolution.resolutions.removeAll { $0.desc.hasPrefix("External Display") }
		// Restore the internal display frame so the main renderer fills the correct bounds.
		activeParsecVC?.reconfigureForInternalDisplay()
	}
	
	func updateVideoStream(_ parsecViewController: ParsecViewController?) {
		DispatchQueue.main.async { [weak self] in
			guard let self = self else { return }

			// Track the active session so hot-plug can restore the stream automatically.
			self.activeParsecVC = parsecViewController

			if parsecViewController == nil {
				// Session ended — show standby screen on external display.
				self.hostingController?.rootView = ExternalDisplayView()
				return
			}

			if let hostingController = self.hostingController {
				// Hosting controller still alive: update the view (reuses ExternalDisplayViewController).
				hostingController.rootView = ExternalDisplayView(parsecViewController: parsecViewController)
			} else if let windowScene = UIApplication.shared.connectedScenes
				.compactMap({ $0 as? UIWindowScene })
				.first(where: { $0.screen != UIScreen.main }) {
				// External display reconnected or first stream — set up the window.
				self.setupExternalDisplay(windowScene: windowScene)
			}
		}
	}
	
	
}
