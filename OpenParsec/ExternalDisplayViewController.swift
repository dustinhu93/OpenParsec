import UIKit
import ParsecSDK

class ExternalDisplayViewController: UIViewController {
	private let mainParsecVC: ParsecViewController
	private var glkView: ParsecPlayground!
	private var gamePadController: GamepadController!
	private var touchController: TouchController!
	private var u: UIImageView?
	private var lastImg: CGImage?
	private var lastLongPressPoint: CGPoint = CGPoint()
	
	override var prefersPointerLocked: Bool {
		return true
	}
	
	override var prefersHomeIndicatorAutoHidden: Bool {
		return true
	}
	
	init(mainParsecVC: ParsecViewController) {
		self.mainParsecVC = mainParsecVC
		super.init(nibName: nil, bundle: nil)
	}
	
	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}
	
	override func viewDidLoad() {
		super.viewDidLoad()
		
		self.glkView = ParsecGLKViewController(viewController: self, updateImage: updateImage)
		self.glkView.viewDidLoad()
		
		self.gamePadController = GamepadController(viewController: self)
		self.touchController = TouchController(viewController: self)
		self.gamePadController.viewDidLoad()
		self.touchController.viewDidLoad()
		
		u = UIImageView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
		view.addSubview(u!)
		
		becomeFirstResponder()
		setNeedsUpdateOfPrefersPointerLocked()
		
		let pointerInteraction = UIPointerInteraction(delegate: self)
		view.addInteraction(pointerInteraction)
		
		view.isMultipleTouchEnabled = true
		view.isUserInteractionEnabled = true
		
		setupGestureRecognizers()
		updateExternalDisplaySize()
		
		NotificationCenter.default.post(name: Notification.Name("ExternalDisplayDidBecomeActive"), object: nil)
	}
	
	override func viewWillDisappear(_ animated: Bool) {
		super.viewWillDisappear(animated)
		NotificationCenter.default.post(name: Notification.Name("ExternalDisplayDidBecomeInactive"), object: nil)
	}
	
	func updateExternalDisplaySize() {
		guard let window = view.window else { return }
		
		let screen = window.screen  // This is not optional in iOS 13+
		let bounds = screen.bounds
		let scale = screen.scale
		
		glkView.updateSize(width: bounds.width, height: bounds.height)
		CParsec.setFrame(bounds.width, bounds.height, scale)
		
		print("External display configured: \(bounds.width)x\(bounds.height) @ \(scale)x scale")
	}
	
	func updateImage() {
		if CParsec.mouseInfo.cursorImg != nil && !CParsec.mouseInfo.cursorHidden {
			if lastImg != CParsec.mouseInfo.cursorImg {
				u!.image = UIImage(cgImage: CParsec.mouseInfo.cursorImg!)
				lastImg = CParsec.mouseInfo.cursorImg!
			}
			
			u?.frame = CGRect(
				x: Int(CParsec.mouseInfo.mouseX) - Int(Float(CParsec.mouseInfo.cursorHotX) * SettingsHandler.cursorScale),
				y: Int(CParsec.mouseInfo.mouseY) - Int(Float(CParsec.mouseInfo.cursorHotY) * SettingsHandler.cursorScale),
				width: Int(Float(CParsec.mouseInfo.cursorWidth) * SettingsHandler.cursorScale),
				height: Int(Float(CParsec.mouseInfo.cursorHeight) * SettingsHandler.cursorScale)
			)
		} else {
			u?.image = nil
		}
	}
	
	override func viewDidAppear(_ animated: Bool) {
		super.viewDidAppear(animated)
		if let parent = parent {
			parent.setChildForHomeIndicatorAutoHidden(self)
			parent.setChildViewControllerForPointerLock(self)
		}
		updateExternalDisplaySize()
	}
	
	override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
		super.viewWillTransition(to: size, with: coordinator)
		coordinator.animate(alongsideTransition: nil) { _ in
			self.updateExternalDisplaySize()
		}
	}
	
	private func setupGestureRecognizers() {
		let panGestureRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePanGesture(_:)))
		panGestureRecognizer.delegate = self
		view.addGestureRecognizer(panGestureRecognizer)
		
		let singleFingerTapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleSingleFingerTap(_:)))
		singleFingerTapGestureRecognizer.numberOfTouchesRequired = 1
		singleFingerTapGestureRecognizer.allowedTouchTypes = [0, 2]
		view.addGestureRecognizer(singleFingerTapGestureRecognizer)
		
		let twoFingerTapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap(_:)))
		twoFingerTapGestureRecognizer.numberOfTouchesRequired = 2
		twoFingerTapGestureRecognizer.allowedTouchTypes = [0]
		view.addGestureRecognizer(twoFingerTapGestureRecognizer)
		
		let threeFingerTapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleThreeFingerTap(_:)))
		threeFingerTapGestureRecognizer.numberOfTouchesRequired = 3
		threeFingerTapGestureRecognizer.allowedTouchTypes = [0]
		view.addGestureRecognizer(threeFingerTapGestureRecognizer)
		
		let longPressGestureRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
		longPressGestureRecognizer.numberOfTouchesRequired = 1
		longPressGestureRecognizer.allowedTouchTypes = [0, 2]
		view.addGestureRecognizer(longPressGestureRecognizer)
	}
	
	@objc func handlePanGesture(_ gestureRecognizer: UIPanGestureRecognizer) {
		if gestureRecognizer.numberOfTouches == 2 {
			let velocity = gestureRecognizer.velocity(in: gestureRecognizer.view)
			
			if abs(velocity.y) > 2 {
				CParsec.sendWheelMsg(x: 0, y: Int32(Float(velocity.y) / 20 * SettingsHandler.mouseSensitivity))
				return
			}
			if SettingsHandler.cursorMode == .direct {
				let location = gestureRecognizer.location(in: gestureRecognizer.view)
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
	
	@objc func handleSingleFingerTap(_ gestureRecognizer: UITapGestureRecognizer) {
		let location = gestureRecognizer.location(in: gestureRecognizer.view)
		touchController.onTap(typeOfTap: 1, location: location)
	}
	
	@objc func handleTwoFingerTap(_ gestureRecognizer: UITapGestureRecognizer) {
		let location: CGPoint
		switch SettingsHandler.rightClickPosition {
		case .firstFinger:
			location = gestureRecognizer.location(ofTouch: 0, in: gestureRecognizer.view)
		case .secondFinger:
			location = gestureRecognizer.location(ofTouch: 1, in: gestureRecognizer.view)
		default:
			location = gestureRecognizer.location(in: gestureRecognizer.view)
		}
		touchController.onTap(typeOfTap: 3, location: location)
	}
	
	@objc func handleThreeFingerTap(_ gestureRecognizer: UITapGestureRecognizer) {
		mainParsecVC.showKeyboard()
	}
	
	@objc func handleLongPress(_ gestureRecognizer: UIGestureRecognizer) {
		if SettingsHandler.cursorMode != .touchpad {
			return
		}
		let button = ParsecMouseButton.init(rawValue: 1)
		
		if gestureRecognizer.state == .began {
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
	
	override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
		for press in presses {
			CParsec.sendKeyboardMessage(event: KeyBoardKeyEvent(input: press.key, isPressBegin: true))
		}
	}
	
	override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
		for press in presses {
			CParsec.sendKeyboardMessage(event: KeyBoardKeyEvent(input: press.key, isPressBegin: false))
		}
	}
}

extension ExternalDisplayViewController: UIGestureRecognizerDelegate {
	
}

extension ExternalDisplayViewController: UIPointerInteractionDelegate {
	func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
		return UIPointerStyle.hidden()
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
