//
//  PoinerRegion.swift
//  OpenParsec
//
//  Created by s s on 2024/5/11.
//

import Foundation
import UIKit
import GameController
import ParsecSDK


protocol ParsecPlayground {
	init(viewController: UIViewController, updateImage: @escaping () -> Void)
	func viewDidLoad()
	func viewDidAppear()
	func cleanUp()
	func updateSize(width: CGFloat, height: CGFloat)
}


class ParsecViewController :UIViewController {
	var glkView: ParsecPlayground!
	var gamePadController: GamepadController!
	var touchController: TouchController!
	var u:UIImageView?
	var lastImg: CGImage?
	
	var lastLongPressPoint : CGPoint = CGPoint()

	// Tracks per-key repeat timers for held physical keyboard keys.
	// Key: UIKey identity (using keyCode + modifierFlags); Value: (event, timer)
	private var keyRepeatTimers: [String: Timer] = [:]

	var keyboardAccessoriesView : UIView?
	var keyboardHeight : CGFloat = 0.0
	var isOnExternalDisplay: Bool = false
	
	// Tracks whether the app is currently requesting pointer lock.
	// Set to false to release the cursor (e.g. when the overlay menu is open).
	private var pointerLockPreferred = true

	// Set to true by ParsecView.disableOverlay() / noOverlay. Prevents
	// updateDefaultEscapeZone from re-enabling the zone after it was deliberately
	// disabled for the session.
	private var escapeZoneDisabled = false

	// When true, inputView returns nil → system keyboard is shown.
	// When false, inputView returns a zero-size UIView → becomeFirstResponder() is safe
	// to call at any time without triggering keyboard display.
	private var showingKeyboard = false

	// Returning a non-nil inputView suppresses the system keyboard entirely.
	// The responder still receives pressesBegan for physical keys — only the
	// software keyboard panel is blocked. Set showingKeyboard = true and call
	// reloadInputViews() to show the real keyboard on demand.
	override var inputView: UIView? {
		return showingKeyboard ? nil : UIView(frame: .zero)
	}

	override var prefersPointerLocked: Bool {
		return pointerLockPreferred
	}

	// Notified whenever the effective pointer-lock state changes. ParsecView uses this to
	// reactively disable overlay hit-testing while the cursor is locked.
	var onPointerLockChanged: ((Bool) -> Void)?

	// Last value sent through onPointerLockChanged, so duplicates are not reported.
	private var lastReportedPointerLock: Bool?

	/// True only when the cursor is really captured: the app asks for the lock, the system
	/// granted it to this scene, and a mouse or trackpad is connected. On iPhone (no pointer
	/// lock) or with touch only, this stays false so the overlay icon remains tappable.
	var isPointerEffectivelyLocked: Bool {
		guard pointerLockPreferred else { return false }
		let sceneLocked = viewIfLoaded?.window?.windowScene?.pointerLockState?.isLocked ?? false
		return sceneLocked && !GCMouse.mice().isEmpty
	}

	/// Records the current effective lock state without notifying; used for the initial sync.
	@discardableResult
	func syncPointerLockState() -> Bool {
		let locked = isPointerEffectivelyLocked
		lastReportedPointerLock = locked
		return locked
	}

	@objc private func reportPointerLockState() {
		let locked = isPointerEffectivelyLocked
		guard locked != lastReportedPointerLock else { return }
		lastReportedPointerLock = locked
		onPointerLockChanged?(locked)
	}

	func setPointerLockPreferred(_ locked: Bool) {
		guard pointerLockPreferred != locked else { return }
		pointerLockPreferred = locked
		gamePadController.isPointerLockRequested = locked
		if locked {
			gamePadController.resetVirtualCursor(to: hostCursorViewPosition())
			// inputView returns a zero-size view so becomeFirstResponder() never triggers
			// the software keyboard, regardless of gesture context.
			becomeFirstResponder()
			propagatePointerLockChain()
		}
		setNeedsUpdateOfPrefersPointerLocked()
		reportPointerLockState()
	}

	// Returns the host cursor's current position in view coordinates.
	// Both the virtual cursor and host cursor receive identical deltas while locked,
	// so seeding from this position keeps them aligned throughout the session.
	// Falls back to view centre when no cursor data has arrived yet (fresh connect).
	private func hostCursorViewPosition() -> CGPoint {
		let mx = CGFloat(CParsec.mouseInfo.mouseX)
		let my = CGFloat(CParsec.mouseInfo.mouseY)
		let bounds = view.bounds
		if mx == 0 && my == 0 {
			return CGPoint(x: bounds.width / 2, y: bounds.height / 2)
		}
		// mouseX/Y are already in the view's coordinate space (Parsec uses the frame
		// dimensions set via CParsec.setFrame, which matches view.bounds).
		return CGPoint(
			x: min(bounds.width,  max(0, mx)),
			y: min(bounds.height, max(0, my))
		)
	}

	/// Pass .zero to permanently disable escape detection for the session (overlay hidden).
	/// Any other rect sets the zone directly.
	func setEscapeZone(_ rect: CGRect) {
		if rect == .zero { escapeZoneDisabled = true }
		gamePadController.escapeZoneRect = rect
	}

	// Cmd+Option+L toggles cursor lock locally, before the key event reaches Parsec.
	// UIKit dispatches UIKeyCommand matches first and does NOT call pressesBegan for them,
	// so the host game never sees this combo. This is the only escape when the app window
	// is on the external display and the cursor is captured by the stream.
	override var keyCommands: [UIKeyCommand]? {
		let cmd = UIKeyCommand(input: "l", modifierFlags: [.command, .alternate],
		                       action: #selector(togglePointerLockShortcut))
		cmd.discoverabilityTitle = "Toggle Cursor Lock"
		return [cmd]
	}

	@objc private func togglePointerLockShortcut() {
		setPointerLockPreferred(!pointerLockPreferred)
	}
	
	override var prefersHomeIndicatorAutoHidden : Bool {
		return true
	}
	
	init() {
		super.init(nibName: nil, bundle: nil)
		
		self.glkView = ParsecGLKViewController(viewController: self, updateImage: updateImage)
		
		self.gamePadController = GamepadController(viewController: self)
		self.gamePadController.onPointerEscapeEdge = { [weak self] in
			guard let self else { return }
			setPointerLockPreferred(false)
		}
		self.touchController = TouchController(viewController: self)
	}
	
	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}
	
	func updateImage() {
		if CParsec.mouseInfo.cursorImg != nil && !CParsec.mouseInfo.cursorHidden {
			if lastImg != CParsec.mouseInfo.cursorImg{
				u!.image = UIImage(cgImage: CParsec.mouseInfo.cursorImg!)
				lastImg = CParsec.mouseInfo.cursorImg!
			}

			u?.frame = CGRect(x: Int(CParsec.mouseInfo.mouseX) - Int(Float(CParsec.mouseInfo.cursorHotX) * SettingsHandler.cursorScale),
							  y: Int(CParsec.mouseInfo.mouseY) - Int(Float(CParsec.mouseInfo.cursorHotY) * SettingsHandler.cursorScale),
							  width: Int(Float(CParsec.mouseInfo.cursorWidth) * SettingsHandler.cursorScale),
							  height: Int(Float(CParsec.mouseInfo.cursorHeight) * SettingsHandler.cursorScale))
			
		} else {
			u?.image = nil
		}
	}
	
	override func viewDidLoad() {
		glkView.viewDidLoad()
		touchController.viewDidLoad()
		gamePadController.viewDidLoad()
		
		u = UIImageView(frame: CGRect(x: 0,y: 0,width: 100, height: 100))
		view.addSubview(u!)

		becomeFirstResponder()
		setNeedsUpdateOfPrefersPointerLocked()
		
		let pointerInteraction = UIPointerInteraction(delegate: self)
		view.addInteraction(pointerInteraction)
		
		view.isMultipleTouchEnabled = true
		view.isUserInteractionEnabled = true

		let panGestureRecognizer = UIPanGestureRecognizer(target:self, action:#selector(self.handlePanGesture(_:)))
		panGestureRecognizer.delegate = self
		view.addGestureRecognizer(panGestureRecognizer)

		
		
		// Add tap gesture recognizer for single-finger touch
		let singleFingerTapGestureRecognizer = UITapGestureRecognizer(target:self, action:#selector(handleSingleFingerTap(_:)))
		singleFingerTapGestureRecognizer.numberOfTouchesRequired = 1
		singleFingerTapGestureRecognizer.allowedTouchTypes = [0, 2]
		view.addGestureRecognizer(singleFingerTapGestureRecognizer)

		// Add tap gesture recognizer for two-finger touch
		let twoFingerTapGestureRecognizer = UITapGestureRecognizer(target:self, action:#selector(handleTwoFingerTap(_:)))
		twoFingerTapGestureRecognizer.numberOfTouchesRequired = 2
		twoFingerTapGestureRecognizer.allowedTouchTypes = [0]
		view.addGestureRecognizer(twoFingerTapGestureRecognizer)
		//		view.frame = CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: UIScreen.main.bounds.height)
		//		view.backgroundColor = UIColor(red: 0x66, green: 0xcc, blue: 0xff, alpha: 1.0)
		
		let threeFingerTapGestureRecognizer = UITapGestureRecognizer(target:self, action:#selector(handleThreeFinderTap(_:)))
		threeFingerTapGestureRecognizer.numberOfTouchesRequired = 3
		threeFingerTapGestureRecognizer.allowedTouchTypes = [0]
		view.addGestureRecognizer(threeFingerTapGestureRecognizer)
		
		let longPressGestureRecognizer = UILongPressGestureRecognizer(target:self, action:#selector(handleLongPress(_:)))
		longPressGestureRecognizer.numberOfTouchesRequired = 1
		longPressGestureRecognizer.allowedTouchTypes = [0, 2]
		view.addGestureRecognizer(longPressGestureRecognizer)
		
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(keyboardWillShow),
			name: UIResponder.keyboardWillShowNotification,
			object: nil
		)
		
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(keyboardWillHide),
			name: UIResponder.keyboardWillHideNotification,
			object: nil
		)

		NotificationCenter.default.addObserver(
			self,
			selector: #selector(externalDisplayDidBecomeActive),
			name: Notification.Name("ExternalDisplayDidBecomeActive"),
			object: nil
		)

		NotificationCenter.default.addObserver(
			self,
			selector: #selector(externalDisplayDidBecomeInactive),
			name: Notification.Name("ExternalDisplayDidBecomeInactive"),
			object: nil
		)

		// Re-evaluate the effective lock when the system grants or releases pointer lock,
		// or when a mouse/trackpad comes or goes.
		for name in [UIPointerLockState.didChangeNotification,
		             NSNotification.Name.GCMouseDidConnect,
		             NSNotification.Name.GCMouseDidDisconnect] {
			NotificationCenter.default.addObserver(
				self,
				selector: #selector(pointerLockEnvironmentChanged),
				name: name,
				object: nil
			)
		}
	}

	@objc private func pointerLockEnvironmentChanged() {
		DispatchQueue.main.async { [weak self] in self?.reportPointerLockState() }
	}
	
	override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
		super.viewWillTransition(to: size, with: coordinator)
		// When an external display is active it owns the Parsec frame size.
		// Ignore internal display rotation so the external feed is not resized.
		guard !isOnExternalDisplay else { return }

		let h = size.height
		let w = size.width

		self.glkView.updateSize(width: w, height: h)
		CParsec.setFrame(w, h, UIScreen.main.scale)
		coordinator.animate(alongsideTransition: nil) { [weak self] _ in
			guard let self else { return }
			// Synchronise windowed state immediately after a resize (e.g. Stage Manager
			// restore-to-floating). sceneDidBecomeActive only fires on focus changes, so
			// without this call isWindowed stays stale and pointer lock isn't released.
			if let windowScene = view.window?.windowScene {
				ExternalDisplayManager.shared.updateWindowedState(for: windowScene)
			}
			updateDefaultEscapeZone()
			// Reset the virtual cursor to a valid position in the new view bounds
			// (the old position may be out of range after a resize or rotation).
			gamePadController.resetVirtualCursor(to: hostCursorViewPosition())
			// Re-propagate the pointer lock chain — UIKit resets it on layout changes.
			if pointerLockPreferred {
				propagatePointerLockChain()
				setNeedsUpdateOfPrefersPointerLocked()
			}
		}
	}

	/// Re-propagates the pointer lock chain and asks the system to re-evaluate.
	/// Call after any layout/windowed-state change to ensure the OS re-grants the lock.
	func refreshPointerLock() {
		guard pointerLockPreferred else { return }
		propagatePointerLockChain()
		setNeedsUpdateOfPrefersPointerLocked()
	}

	/// Called after an external display is unplugged to restore the GL frame to internal
	/// display dimensions. Without this the frame stays sized for the external display.
	func reconfigureForInternalDisplay() {
		let bounds = UIScreen.main.bounds
		glkView?.updateSize(width: bounds.width, height: bounds.height)
		CParsec.setFrame(bounds.width, bounds.height, UIScreen.main.scale)
	}
	
	override func viewDidAppear(_ animated: Bool) {
		super.viewDidAppear(animated)
		glkView.viewDidAppear()
		if let parent = parent {
			parent.setChildForHomeIndicatorAutoHidden(self)
		}
		propagatePointerLockChain()
		// Set the zone BEFORE seeding the cursor so the in-zone fallback fires correctly.
		updateDefaultEscapeZone()
		gamePadController.resetVirtualCursor(to: hostCursorViewPosition())
	}

	// Top-left escape zone that covers the overlay icon.
	// Zone is defined in SCREEN-COORDINATE points (~100pt square around the icon) and then
	// scaled to view-coordinate units using the view-to-screen ratio. This keeps the zone
	// tied to the actual icon area regardless of the Parsec stream resolution stored in
	// view.bounds — a 15%-of-view-bounds zone was triggering for normal work on the left
	// side of the stream because view.bounds can be much larger than the screen.
	// ParsecView calls setEscapeZone(.zero) to disable it when the overlay is hidden.
	private func updateDefaultEscapeZone() {
		guard !escapeZoneDisabled else { return }
		let bounds = view.bounds
		let screen = view.window?.screen ?? UIScreen.main
		let screenSize = screen.bounds.size
		// Icon occupies ~80×80 screen pts (16pt padding + 48pt icon). Use 100pt as trigger
		// margin; add 30pt height on external display where a spacer row sits above the icon.
		let zoneScreenW: CGFloat = 100
		let zoneScreenH: CGFloat = isOnExternalDisplay ? 130 : 100
		// Scale the screen-pt zone into view-coordinate units.
		let scaleX = bounds.width  / screenSize.width
		let scaleY = bounds.height / screenSize.height
		let zone = CGRect(x: 0, y: 0, width: zoneScreenW * scaleX, height: zoneScreenH * scaleY)
		print("[Zone] updateDefaultEscapeZone → \(zone) viewBounds=\(bounds) screen=\(screenSize) externalDisplay=\(isOnExternalDisplay)")
		gamePadController.escapeZoneRect = zone
	}

	// Walk every ancestor and wire each one to ask its child for pointer lock preference.
	// Must be called on viewDidAppear AND every time lock is re-requested: the system
	// resets the chain when lock is released, so re-walking is needed for each re-lock.
	private func propagatePointerLockChain() {
		var child: UIViewController = self
		var cursor = self.parent
		while let p = cursor {
			p.setChildViewControllerForPointerLock(child)
			child = p
			cursor = p.parent
		}
	}

	override func viewWillDisappear(_ animated: Bool) {
		super.viewWillDisappear(animated)
		if let parent = parent {
			parent.setChildForHomeIndicatorAutoHidden(nil)
			parent.setChildViewControllerForPointerLock(nil)
		}
		NotificationCenter.default.removeObserver(self, name: UIResponder.keyboardWillShowNotification, object: nil)
		NotificationCenter.default.removeObserver(self, name: UIResponder.keyboardWillHideNotification, object: nil)
		NotificationCenter.default.removeObserver(self, name: Notification.Name("ExternalDisplayDidBecomeActive"), object: nil)
		NotificationCenter.default.removeObserver(self, name: Notification.Name("ExternalDisplayDidBecomeInactive"), object: nil)
		// Clean up GL context so it doesn't persist in the view hierarchy after navigation.
		glkView?.cleanUp()
	}
	
	
	override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
		for press in presses {
			guard let key = press.key else { continue }
			let keyEvent = KeyBoardKeyEvent(input: key, isPressBegin: true)
			CParsec.sendKeyboardMessage(event: keyEvent)

			// Start a repeat timer: 500ms initial delay, then fire every 33ms (~30Hz).
			let timerKey = keyRepeatTimerKey(for: key)
			keyRepeatTimers[timerKey]?.invalidate()
			let repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
				guard let self = self else { return }
				CParsec.sendKeyboardMessage(event: KeyBoardKeyEvent(input: key, isPressBegin: true))
				let continuousTimer = Timer.scheduledTimer(withTimeInterval: 0.033, repeats: true) { [weak self] _ in
					guard let self = self else { return }
					// Only repeat if key is still held (timer still registered).
					if self.keyRepeatTimers[timerKey] != nil {
						CParsec.sendKeyboardMessage(event: KeyBoardKeyEvent(input: key, isPressBegin: true))
					}
				}
				self.keyRepeatTimers[timerKey] = continuousTimer
			}
			keyRepeatTimers[timerKey] = repeatTimer
		}
	}

	override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
		for press in presses {
			guard let key = press.key else { continue }
			let timerKey = keyRepeatTimerKey(for: key)
			keyRepeatTimers[timerKey]?.invalidate()
			keyRepeatTimers.removeValue(forKey: timerKey)
			CParsec.sendKeyboardMessage(event: KeyBoardKeyEvent(input: key, isPressBegin: false))
		}
	}

	override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
		pressesEnded(presses, with: event)
	}

	private func keyRepeatTimerKey(for key: UIKey) -> String {
		return "\(key.keyCode.rawValue)_\(key.modifierFlags.rawValue)"
	}
	
	@objc func keyboardWillShow(_ notification: Notification) {
		if let keyboardFrame: NSValue = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue {
			let keyboardRectangle = keyboardFrame.cgRectValue
			keyboardHeight = keyboardRectangle.height - 50 // minus handle button height
		}
	}
	
	@objc func keyboardWillHide(_ notification: Notification) {
		view.frame.origin.y = 0
	}

	@objc private func externalDisplayDidBecomeActive() {
		isOnExternalDisplay = true
		updateDefaultEscapeZone()
	}

	@objc private func externalDisplayDidBecomeInactive() {
		isOnExternalDisplay = false
		updateDefaultEscapeZone()
	}
	
}

extension ParsecViewController : UIGestureRecognizerDelegate {
	
	@objc func handlePanGesture(_ gestureRecognizer:UIPanGestureRecognizer)
	{
		//		print("number = \(gestureRecognizer.numberOfTouches) status = \(gestureRecognizer.state.rawValue)")
		if gestureRecognizer.numberOfTouches == 2 {
			let velocity = gestureRecognizer.velocity(in: gestureRecognizer.view)
			
			if abs(velocity.y) > 2 {
				// Run your function when the user uses two fingers and swipes upwards
				CParsec.sendWheelMsg(x: 0, y: Int32(Float(velocity.y) / 20 * SettingsHandler.mouseSensitivity))
				return
			}
			if SettingsHandler.cursorMode == .direct {
				let location = gestureRecognizer.location(in:gestureRecognizer.view)
				touchController.onTouch(typeOfTap: 1, location: location, state: gestureRecognizer.state)
			}

		} else if gestureRecognizer.numberOfTouches == 1 {

			if SettingsHandler.cursorMode == .direct {
				let position = gestureRecognizer.location(in: gestureRecognizer.view)
				CParsec.sendMousePosition(Int32(position.x), Int32(position.y))
			} else {
				let delta = gestureRecognizer.velocity(in: gestureRecognizer.view)
				CParsec.sendMouseDelta(Int32(Float(delta.x) / 60 * SettingsHandler.mouseSensitivity), Int32(Float(delta.y) / 60 * SettingsHandler.mouseSensitivity))
			}

			
			if gestureRecognizer.state == .began && SettingsHandler.cursorMode == .direct {
				let button = ParsecMouseButton.init(rawValue: 1)
				CParsec.sendMouseClickMessage(button, true)
			}
			
		} else if gestureRecognizer.numberOfTouches == 0 {
			if (gestureRecognizer.state == .ended || gestureRecognizer.state == .cancelled) && SettingsHandler.cursorMode == .direct {
				let button = ParsecMouseButton.init(rawValue: 1)
				CParsec.sendMouseClickMessage(button, false)
			}
		}
		
		
	}
	
	@objc func handleSingleFingerTap(_ gestureRecognizer:UITapGestureRecognizer)
	{
		let location = gestureRecognizer.location(in:gestureRecognizer.view)
		touchController.onTap(typeOfTap: 1, location: location)
		
	}
	
	@objc func handleTwoFingerTap(_ gestureRecognizer:UITapGestureRecognizer)
	{
		let location : CGPoint;
		switch SettingsHandler.rightClickPosition {
		case .firstFinger:
			location = gestureRecognizer.location(ofTouch: 0, in: gestureRecognizer.view)
			break;
		case .secondFinger:
			location = gestureRecognizer.location(ofTouch: 1, in: gestureRecognizer.view)
			break
		default:
			location = gestureRecognizer.location(in: gestureRecognizer.view)
		}

		touchController.onTap(typeOfTap: 3, location: location)
	}
	
	@objc func handleThreeFinderTap(_ gestureRecognizer:UITapGestureRecognizer) {
		showKeyboard()
	}
	
	@objc func handleLongPress(_ gestureRecognizer:UIGestureRecognizer) {
		if SettingsHandler.cursorMode != .touchpad {
			return
		}
		let button = ParsecMouseButton.init(rawValue: 1)
		
		if gestureRecognizer.state == .began{
			CParsec.sendMouseClickMessage(button, true)
			lastLongPressPoint = gestureRecognizer.location(in: gestureRecognizer.view)
		} else if gestureRecognizer.state == .ended {
			CParsec.sendMouseClickMessage(button, false)
		} else if gestureRecognizer.state == .changed {
			let newLocation = gestureRecognizer.location(in: gestureRecognizer.view)
			CParsec.sendMouseDelta(
				Int32(Float(newLocation.x - lastLongPressPoint.x) * SettingsHandler.mouseSensitivity),
				Int32(Float(newLocation.y - lastLongPressPoint.y) * SettingsHandler.mouseSensitivity)
			)
			lastLongPressPoint = newLocation
		}
	}

}

extension ParsecViewController : UIPointerInteractionDelegate {
	func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
		// Hide cursor while locked (the Parsec remote cursor serves as feedback).
		// Return nil while unlocked so the system cursor is visible and interactive.
		return pointerLockPreferred ? UIPointerStyle.hidden() : nil
	}


	func pointerInteraction(_ inter: UIPointerInteraction, regionFor request: UIPointerRegionRequest, defaultRegion: UIPointerRegion) -> UIPointerRegion? {
		let loc = request.location
		if let iv = view!.hitTest(loc, with: nil) {
			let rect = view!.convert(iv.bounds, from: iv)
			let region = UIPointerRegion(rect: rect, identifier: iv.tag)
			return region
		}
		return nil
	}
	
}

class KeyBoardButton : UIButton {
	let keyText : String
	let isToggleable : Bool
	var isOn = false
	
	required init(keyText: String, isToggleable: Bool) {
		self.keyText = keyText
		self.isToggleable = isToggleable
		super.init(frame: .zero)
		addTarget(self, action: #selector(handleTouchDown), for: .touchDown)
		addTarget(self, action: #selector(handleTouchUp), for: [.touchUpInside, .touchDragExit, .touchCancel])
			
	}
	
	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}
	
	// Add a press-down animation for feedback
	@objc private func handleTouchDown() {
		self.alpha = 0.5
	}
	
	// Restore to normal state when touch ends
	@objc private func handleTouchUp() {
		UIView.animate(withDuration: 0.2) {
			self.alpha = 1.0
		}
	}
}

// MARK: - Virtual Keyboard
extension ParsecViewController : UIKeyInput, UITextInputTraits {
	var hasText: Bool {
		return true
	}
	
	var keyboardType: UIKeyboardType {
		get {
			return .asciiCapable
		}
		set {
			
		}
	}
	
	override var canBecomeFirstResponder: Bool {
		return true
	}

	func insertText(_ text: String) {
		CParsec.sendVirtualKeyboardInput(text: text)
	}

	func deleteBackward() {
		CParsec.sendVirtualKeyboardInput(text: "BACKSPACE")
	}
	
	// copied from moonlight https://github.com/moonlight-stream/moonlight-ios/blob/022352c1667788d8626b659d984a290aa5c25e17/Limelight/Input/StreamView.m#L393
	override var inputAccessoryView: UIView? {
		guard showingKeyboard else { return nil }
		if let keyboardAccessoriesView {
			return keyboardAccessoriesView
		}
		let containerView = UIStackView(frame: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 94))
		containerView.translatesAutoresizingMaskIntoConstraints = false
		
		let customToolbarView = UIToolbar(frame: CGRect(x: 0, y: 50, width: self.view.bounds.size.width, height: 44))
		customToolbarView.translatesAutoresizingMaskIntoConstraints = false
		
		let scrollView = UIScrollView()
		scrollView.showsHorizontalScrollIndicator = false
		scrollView.translatesAutoresizingMaskIntoConstraints = false
		
		let buttonStackView = UIStackView()
		buttonStackView.axis = .horizontal
		buttonStackView.distribution = .equalSpacing
		buttonStackView.alignment = .center
		buttonStackView.spacing = 8
		buttonStackView.translatesAutoresizingMaskIntoConstraints = false

		let windowsBarButton = createKeyboardButton(displayText: "Cmd", keyText: "LGUI", isToggleable: true)
		let escapeBarButton = createKeyboardButton(displayText: "Esc", keyText: "UIKeyInputEscape", isToggleable: false)
		let controlBarButton = createKeyboardButton(displayText: "Ctrl", keyText: "CONTROL", isToggleable: true)
		let altBarButton = createKeyboardButton(displayText: "Alt", keyText: "LALT", isToggleable: true)
		let deleteBarButton = createKeyboardButton(displayText: "Del", keyText: "DELETE", isToggleable: false)
		let f1Button = createKeyboardButton(displayText: "F1", keyText: "F1", isToggleable: false)
		let f2Button = createKeyboardButton(displayText: "F2", keyText: "F2", isToggleable: false)
		let f3Button = createKeyboardButton(displayText: "F3", keyText: "F3", isToggleable: false)
		let f4Button = createKeyboardButton(displayText: "F4", keyText: "F4", isToggleable: false)
		let f5Button = createKeyboardButton(displayText: "F5", keyText: "F5", isToggleable: false)
		let f6Button = createKeyboardButton(displayText: "F6", keyText: "F6", isToggleable: false)
		let f7Button = createKeyboardButton(displayText: "F7", keyText: "F7", isToggleable: false)
		let f8Button = createKeyboardButton(displayText: "F8", keyText: "F8", isToggleable: false)
		let f9Button = createKeyboardButton(displayText: "F9", keyText: "F9", isToggleable: false)
		let f10Button = createKeyboardButton(displayText: "F10", keyText: "F10", isToggleable: false)
		let f11Button = createKeyboardButton(displayText: "F11", keyText: "F11", isToggleable: false)
		let f12Button = createKeyboardButton(displayText: "F12", keyText: "F12", isToggleable: false)
		let upButton = createKeyboardButton(displayText: "↑", keyText: "UP", isToggleable: false)
		let downButton = createKeyboardButton(displayText: "↓", keyText: "DOWN", isToggleable: false)
		let leftButton = createKeyboardButton(displayText: "←", keyText: "LEFT", isToggleable: false)
		let rightButton = createKeyboardButton(displayText: "→", keyText: "RIGHT", isToggleable: false)
		

		let buttons = [windowsBarButton, escapeBarButton, controlBarButton, altBarButton, deleteBarButton,
					   f1Button, f2Button, f3Button, f4Button, f5Button, f6Button, f7Button, f8Button, f9Button, f10Button, f11Button, f12Button,
								   upButton, downButton, leftButton, rightButton
		]
		
		for button in buttons {
			buttonStackView.addArrangedSubview(button)
		}
		
		scrollView.addSubview(buttonStackView)
		
		
		
		let scrollViewContainer = UIView()
		scrollViewContainer.translatesAutoresizingMaskIntoConstraints = false
		scrollViewContainer.addSubview(scrollView)

		
		NSLayoutConstraint.activate([
			scrollView.leadingAnchor.constraint(equalTo: scrollViewContainer.leadingAnchor),
			scrollView.trailingAnchor.constraint(equalTo: scrollViewContainer.trailingAnchor),
			scrollView.topAnchor.constraint(equalTo: scrollViewContainer.topAnchor),
			scrollView.bottomAnchor.constraint(equalTo: scrollViewContainer.bottomAnchor)
		])
		
		NSLayoutConstraint.activate([
			scrollViewContainer.heightAnchor.constraint(equalToConstant: 44),
			scrollViewContainer.widthAnchor.constraint(greaterThanOrEqualToConstant: 100)
		])

		// 10. Set constraints for the stack view inside the scroll view
		NSLayoutConstraint.activate([
			buttonStackView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
			buttonStackView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
			buttonStackView.topAnchor.constraint(equalTo: scrollView.topAnchor),
			buttonStackView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
			buttonStackView.heightAnchor.constraint(equalTo: scrollView.heightAnchor)
		])
		
		
		let container2 = UIStackView()
		container2.axis = .horizontal
		container2.distribution = .fill
		container2.alignment = .center
		container2.addArrangedSubview(scrollViewContainer)
		
		let doneButton2 = UIButton()
		doneButton2.setTitle("Done", for: .normal)
		doneButton2.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
		if #available(iOS 15.0, *) {
			doneButton2.setTitleColor(.tintColor,  for: .normal)
		}
		container2.addArrangedSubview(doneButton2)

		let scrollViewBarButton = UIBarButtonItem(customView: container2)
		
		customToolbarView.setItems([scrollViewBarButton], animated: false)
		
		
		// Create a draggable handle button
		let handleButton = UIButton(type: .system)
		handleButton.setTitle("↑↓", for: .normal)
		handleButton.backgroundColor = UIColor.systemGray.withAlphaComponent(0.5)
		handleButton.translatesAutoresizingMaskIntoConstraints = false
		
		let panGestureRecognizer = UIPanGestureRecognizer(target:self, action:#selector(self.handleDragGesture(_:)))
		panGestureRecognizer.maximumNumberOfTouches = 1
		handleButton.addGestureRecognizer(panGestureRecognizer)
		
		handleButton.layer.cornerRadius = 20
		containerView.addSubview(handleButton)
		
		containerView.addSubview(customToolbarView)
		
		NSLayoutConstraint.activate([
			customToolbarView.widthAnchor.constraint(equalTo: containerView.widthAnchor),
			customToolbarView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
			customToolbarView.heightAnchor.constraint(equalToConstant: 44)
		])
		
		NSLayoutConstraint.activate([
			handleButton.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
			handleButton.topAnchor.constraint(equalTo: containerView.topAnchor),
			handleButton.widthAnchor.constraint(equalToConstant: 40),
			handleButton.heightAnchor.constraint(equalToConstant: 40)
		])
		
		NSLayoutConstraint.activate([
			containerView.heightAnchor.constraint(equalToConstant: 94),
			containerView.widthAnchor.constraint(greaterThanOrEqualToConstant: 200)
		])
		
		keyboardAccessoriesView = containerView
		return containerView
	}
	
	func createKeyboardButton(displayText: String, keyText: String, isToggleable: Bool) -> UIButton {
		let button = KeyBoardButton(keyText: keyText, isToggleable: isToggleable)
		
		// Set the image and button properties
		button.setTitle(displayText, for: .normal)
		button.titleLabel?.font = UIFont(name: "System", size: 10.0)
		button.frame = CGRect(x: 0, y: 0, width: 36, height: 36)
		button.titleLabel?.frame = CGRect(x: 0, y: 0, width: 30, height: 30)
		if let label = button.titleLabel {
			label.textAlignment = .center
		}
		button.backgroundColor = .black
		button.layer.cornerRadius = 3.0
		
		button.titleLabel?.contentMode = .scaleAspectFit

		// Set target and action for button
		button.addTarget(target, action: #selector(toolbarButtonClicked(_:)), for: .touchUpInside)
		
		return button
	}
	
	@objc func toolbarButtonClicked(_ sender: KeyBoardButton) {
		let isToggleable = sender.isToggleable
		var isOn = sender.isOn

		if isToggleable {
			isOn.toggle()
			if isOn {
				sender.backgroundColor = .lightGray
			} else {
				sender.backgroundColor = .black
			}
		}

		sender.isOn = isOn
		let keyText = sender.keyText

		
		if isToggleable {
			if isOn {
				CParsec.sendVirtualKeyboardInput(text: keyText, isOn: true)
			} else {
				CParsec.sendVirtualKeyboardInput(text: keyText, isOn: false)
			}
		} else {
			CParsec.sendVirtualKeyboardInput(text: keyText)
		}
		
	}
	
	@objc func handleDragGesture(_ gestureRecognizer:UIPanGestureRecognizer) {
		let v = view.frame.origin.y + gestureRecognizer.velocity(in: nil).y / 50.0
		let newY = ParsecSDKBridge.clamp(v, minValue: -keyboardHeight, maxValue: 0)
		view.frame.origin.y = newY
	}

	@objc func doneTapped() {
		showingKeyboard = false
		reloadInputViews()
	}

	@objc func showKeyboard() {
		DispatchQueue.main.async { [weak self] in
			guard let self else { return }
			self.showingKeyboard = true
			self.reloadInputViews()
			// Become first responder in case something else took it while the menu was open.
			if !self.isFirstResponder { _ = self.becomeFirstResponder() }
		}
	}
	
}
