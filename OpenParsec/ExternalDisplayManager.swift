import SwiftUI
import Combine

class ExternalDisplayManager: ObservableObject {
	static let shared = ExternalDisplayManager()

	@Published var isExternalDisplayConnected = false
	@Published var isWindowed = false
	@Published var externalDisplayBounds: CGRect = .zero

	private var externalWindow: UIWindow?
	private var hostingController: UIHostingController<ExternalDisplayView>?
	// Weak reference to the active session's VC so we can restore the stream on hot-plug.
	private weak var activeParsecVC: ParsecViewController?

	init() {
		// Initialise windowed state before checking for displays to avoid a race where
		// checkForExistingDisplays sees isWindowed=false and sets up an external window
		// before sceneDidBecomeActive has a chance to set the correct value.
		if let mainScene = UIApplication.shared.connectedScenes
			.compactMap({ $0 as? UIWindowScene })
			.first(where: { $0.session.role == .windowApplication }) {
			isWindowed = !Self.isSceneFullScreen(mainScene)
		}
		setupNotifications()
		checkForExistingDisplays()
	}

	// MARK: - Full-screen detection

	/// Returns true when the window scene's frame fills its screen.
	///
	/// `windowScene.isFullScreen` on iPadOS 26 may return false even for a traditional
	/// HDMI full-screen session because Apple deprecated `UIRequiresFullScreen` and the
	/// flag behaviour changed. Comparing actual frame sizes is more reliable: a scene is
	/// full-screen when its window exactly fills the screen it lives on.
	static func isSceneFullScreen(_ windowScene: UIWindowScene) -> Bool {
		// Compare the window scene's coordinate-space bounds to the screen bounds.
		// If they match (within 2pt), the scene fills the screen — i.e. it is full-screen.
		//
		// We intentionally avoid windowScene.isFullScreen: on iPadOS 26 Apple deprecated
		// UIRequiresFullScreen and the flag behaviour changed — it may return false even for
		// a traditional HDMI full-screen session. Reading actual geometry is more reliable.
		//
		// effectiveGeometry is iOS 16+; fall back to isFullScreen on earlier versions.
		if #available(iOS 26, *) {
			// On iPadOS 26 Apple deprecated UIRequiresFullScreen, which changed the
			// behaviour of windowScene.isFullScreen — it may return false for a
			// traditional HDMI full-screen session. UIWindowScene.Geometry.coordinateSpace
			// gives us actual frame geometry regardless of that flag.
			let windowSize = windowScene.effectiveGeometry.coordinateSpace.bounds.size
			let screenSize = windowScene.screen.bounds.size
			return abs(windowSize.width  - screenSize.width)  < 2 &&
			       abs(windowSize.height - screenSize.height) < 2
		} else {
			// On iOS < 26, isFullScreen is reliable.
			return windowScene.isFullScreen
		}
	}

	// MARK: - Windowed mode

	/// Called by SceneDelegate when the main app window's full-screen state changes.
	func updateWindowedState(for windowScene: UIWindowScene) {
		setWindowed(!Self.isSceneFullScreen(windowScene))
	}

	private func setWindowed(_ windowed: Bool) {
		guard windowed != isWindowed else { return }
		isWindowed = windowed
		if windowed {
			// App entered windowed mode (Stage Manager, Split View, etc.).
			// Tear down the external display window so Stage Manager can manage both
			// displays freely. In windowed mode the stream lives in the main app window.
			if isExternalDisplayConnected {
				hideExternalDisplay()
			}
		} else {
			// App returned to full screen — check for any connected external display.
			checkForExistingDisplays()
		}
	}

	// MARK: - Scene lifecycle

	/// Synchronously creates (or reuses) the external display window for the given scene.
	///
	/// Only called when !isWindowed. The window is created in ExternalDisplaySceneDelegate's
	/// willConnectTo so it exists before iOS asks for it — this is the earliest possible
	/// moment, minimising the black-screen gap on hot-plug and reconnect.
	@discardableResult
	func connectExternalScene(_ windowScene: UIWindowScene) -> UIWindow {
		// Guard against double-setup when both willConnectTo and didActivateNotification fire.
		if let existing = externalWindow, existing.windowScene === windowScene {
			return existing
		}

		isExternalDisplayConnected = true
		externalDisplayBounds = windowScene.screen.bounds

		// Reuse the existing hostingController if one is alive (hot-replug / reconnect case).
		// Creating a new UIHostingController always creates a new ExternalDisplayViewController
		// with a new GL context, which conflicts with the still-running session.
		if hostingController == nil {
			hostingController = UIHostingController(rootView: ExternalDisplayView(parsecViewController: activeParsecVC))
		} else {
			// Update the view so SwiftUI can pass the current activeParsecVC through
			// updateUIViewController, which calls update(mainParsecVC:) on the existing VC.
			hostingController?.rootView = ExternalDisplayView(parsecViewController: activeParsecVC)
		}

		let window = UIWindow(windowScene: windowScene)
		window.rootViewController = hostingController
		window.isHidden = false
		window.makeKeyAndVisible()
		externalWindow = window

		configureExternalDisplayResolution(screen: windowScene.screen)
		NotificationCenter.default.post(name: Notification.Name("ExternalDisplayDidBecomeActive"), object: nil)

		return window
	}

	// MARK: - Notifications

	private func setupNotifications() {
		NotificationCenter.default.addObserver(
			forName: UIScene.didActivateNotification,
			object: nil,
			queue: .main
		) { [weak self] notification in
			guard let self, !self.isWindowed else { return }
			if let scene = notification.object as? UIWindowScene,
			   Self.isExternalDisplayScene(scene) {
				self.connectExternalScene(scene)
			}
		}

		NotificationCenter.default.addObserver(
			forName: UIScene.didDisconnectNotification,
			object: nil,
			queue: .main
		) { [weak self] notification in
			if let scene = notification.object as? UIWindowScene,
			   Self.isExternalDisplayScene(scene) {
				self?.handleExternalSceneDisconnect()
			}
		}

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

	/// Returns true only for scenes that represent a real physical external display.
	/// On iOS 16+ we use the session role; on older iOS we fall back to screen comparison.
	private static func isExternalDisplayScene(_ scene: UIWindowScene) -> Bool {
		if #available(iOS 16, *) {
			return scene.session.role == .windowExternalDisplayNonInteractive
		} else {
			return scene.screen != UIScreen.main
		}
	}

	private func checkForExistingDisplays() {
		guard !isWindowed else { return }
		if let windowScene = UIApplication.shared.connectedScenes
			.compactMap({ $0 as? UIWindowScene })
			.first(where: { Self.isExternalDisplayScene($0) }) {
			connectExternalScene(windowScene)
		}
	}

	private func handleExternalSceneDisconnect() {
		guard isExternalDisplayConnected else { return }

		// Distinguish between a physical unplug and a transient scene disconnect (e.g. the OS
		// briefly disconnects a non-interactive scene during a display reflow). For a physical
		// unplug UIScreen.didDisconnectNotification fires first, so by the time we reach here
		// UIScreen.screens already has only the built-in screen.
		let physicalScreenGone = UIScreen.screens.allSatisfy { $0 == UIScreen.main }
		if physicalScreenGone {
			hideExternalDisplay()
		} else {
			// Transient disconnect: hide window but preserve hostingController + activeParsecVC
			// so the stream resumes the moment willConnectTo fires again.
			isExternalDisplayConnected = false
			externalWindow?.isHidden = true
			externalWindow = nil
			ParsecResolution.resolutions.removeAll { $0.desc.hasPrefix("External Display") }
		}
	}

	// MARK: - Display management

	public func configureExternalDisplayResolution(screen: UIScreen) {
		let bounds = screen.bounds
		let scale = screen.scale
		let nativeScale = screen.nativeScale

		print("External Display - Bounds: \(bounds), Scale: \(scale), Native Scale: \(nativeScale)")

		DispatchQueue.main.async {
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
		externalWindow?.isHidden = true
		externalWindow = nil
		ParsecResolution.resolutions.removeAll { $0.desc.hasPrefix("External Display") }
		activeParsecVC?.reconfigureForInternalDisplay()
	}

	func updateVideoStream(_ parsecViewController: ParsecViewController?) {
		DispatchQueue.main.async { [weak self] in
			guard let self = self else { return }

			self.activeParsecVC = parsecViewController

			// In windowed mode the stream lives in the main app window — no external window to manage.
			guard !self.isWindowed else { return }

			if parsecViewController == nil {
				self.hostingController?.rootView = ExternalDisplayView()
				return
			}

			if let hostingController = self.hostingController {
				hostingController.rootView = ExternalDisplayView(parsecViewController: parsecViewController)
			} else if let windowScene = UIApplication.shared.connectedScenes
				.compactMap({ $0 as? UIWindowScene })
				.first(where: { Self.isExternalDisplayScene($0) }) {
				self.connectExternalScene(windowScene)
			}
		}
	}
}
