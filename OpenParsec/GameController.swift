import UIKit
import GameController
import ParsecSDK

class GamepadController {

    private let maximumControllerCount: Int = 1
    private(set) var controllers = Set<GCController>()
	private(set) var mice = Set<GCMouse>()
    //private var panRecognizer: UIPanGestureRecognizer!
    weak var delegate: InputManagerDelegate?

	let viewController: UIViewController

	// Virtual cursor tracking. While pointer is locked, deltas are accumulated into
	// (virtualX, virtualY) for escape zone detection.
	private var virtualX: CGFloat = 0
	private var virtualY: CGFloat = 0
	private var debugEventCount: Int = 0

	// Set to the escape zone rect (in view coords). .zero disables detection.
	var escapeZoneRect: CGRect = .zero
	var onPointerEscapeEdge: (() -> Void)?

	// Timer-based zone dwell: fires escapeZoneDwellSeconds after cursor enters the zone.
	// Cancelled when the cursor leaves (with a short jitter-tolerance delay).
	private var zoneEscapeWork: DispatchWorkItem?
	private var zoneCancelWork: DispatchWorkItem?
	private let escapeZoneDwellSeconds: Double = 3.0
	// Jitter tolerance: cursor must be outside the zone for this long before the dwell
	// timer is cancelled. Absorbs micro-movements that briefly cross the zone boundary.
	private let escapeZoneCancelDelay: Double = 0.4

	// Reflects the user's lock intent (set by ParsecViewController.setPointerLockPreferred).
	// Used to gate mouse movement and click forwarding.
	var isPointerLockRequested: Bool = true

	func resetVirtualCursor(to position: CGPoint) {
		let bounds = viewController.view.bounds
		var x = min(bounds.width,  max(0, position.x))
		var y = min(bounds.height, max(0, position.y))
		let wasInZone = !escapeZoneRect.isEmpty && escapeZoneRect.contains(CGPoint(x: x, y: y))
		if wasInZone {
			x = bounds.width  / 2
			y = bounds.height / 2
		}
		print("[Cursor] resetVirtualCursor seed=(\(Int(position.x)),\(Int(position.y))) → (\(Int(x)),\(Int(y))) bounds=\(Int(bounds.width))×\(Int(bounds.height)) zone=\(escapeZoneRect) inZone=\(wasInZone)")
		virtualX = x
		virtualY = y
		zoneCancelWork?.cancel()
		zoneCancelWork = nil
		zoneEscapeWork?.cancel()
		zoneEscapeWork = nil
	}

	init(viewController: UIViewController ) {
		self.viewController = viewController
	}
    
    public func viewDidLoad() {
        
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(self.didConnectController),
                                               name: NSNotification.Name.GCControllerDidConnect,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(self.didDisconnectController),
                                               name: NSNotification.Name.GCControllerDidDisconnect,
                                               object: nil)
		
		NotificationCenter.default.addObserver(self,
											   selector: #selector(self.didMouseConnectController),
											   name: NSNotification.Name.GCMouseDidConnect,
											   object: nil)
		NotificationCenter.default.addObserver(self,
											   selector: #selector(self.didMouseDisconnectController),
											   name: NSNotification.Name.GCMouseDidDisconnect,
											   object: nil)
	    
        GCController.startWirelessControllerDiscovery {}
		self.registerControllerHandler()
		self.registerMouseHandler()

    }
    
    func registerControllerHandler()
	{
		for controller in GCController.controllers() {
			controllers.insert(controller)
			if controllers.count > 1 { break }
			
			delegate?.inputManager(self, didConnect: controller)
			
			controller.extendedGamepad?.dpad.left.pressedChangedHandler =      { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_DPAD_LEFT, pressed) }
			controller.extendedGamepad?.dpad.right.pressedChangedHandler =     { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_DPAD_RIGHT, pressed) }
			controller.extendedGamepad?.dpad.up.pressedChangedHandler =        { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_DPAD_UP, pressed) }
			controller.extendedGamepad?.dpad.down.pressedChangedHandler =      { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_DPAD_DOWN, pressed) }
			
			// buttonA is labeled "X" (blue) on PS4 controller
			controller.extendedGamepad?.buttonA.pressedChangedHandler =        { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_A, pressed) }
			// buttonB is labeled "circle" (red) on PS4 controller
			controller.extendedGamepad?.buttonB.pressedChangedHandler =        { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_B, pressed) }
			// buttonX is labeled "square" (pink) on PS4 controller
			controller.extendedGamepad?.buttonX.pressedChangedHandler =        { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_X, pressed) }
			// buttonY is labeled "triangle" (green) on PS4 controller
			controller.extendedGamepad?.buttonY.pressedChangedHandler =        { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_Y, pressed) }
			
			// buttonOptions is labeled "SHARE" on PS4 controller
			controller.extendedGamepad?.buttonOptions?.pressedChangedHandler = { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_BACK, pressed) }
			// buttonMenu is labeled "OPTIONS" on PS4 controller
			controller.extendedGamepad?.buttonMenu.pressedChangedHandler =     { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_START, pressed) }
			
			controller.extendedGamepad?.leftShoulder.pressedChangedHandler =   { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_LSHOULDER, pressed) }
			controller.extendedGamepad?.rightShoulder.pressedChangedHandler =  { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_RSHOULDER, pressed) }
			
			//controller.extendedGamepad?.leftTrigger.PressedChangedHandler =    { (button, value, pressed) in self.triggerButtonChangedHandler(GAMEPAD_AXIS_TRIGGERL, pressed) }
			controller.extendedGamepad?.leftTrigger.valueChangedHandler =      { (button, value, pressed) in self.triggerChangedHandler(GAMEPAD_AXIS_TRIGGERL, value, pressed) }
			//controller.extendedGamepad?.rightTrigger.pressedChangedHandler =   { (button, value, pressed) in self.triggerButtonChangedHandler(GAMEPAD_AXIS_TRIGGERR, pressed) }
			controller.extendedGamepad?.rightTrigger.valueChangedHandler =     { (button, value, pressed) in self.triggerChangedHandler(GAMEPAD_AXIS_TRIGGERR, value, pressed) }
			
			controller.extendedGamepad?.leftThumbstick.valueChangedHandler =   { (button, xvalue, yvalue) in self.thumbLstickChangedHandler(xvalue, yvalue) }
			controller.extendedGamepad?.rightThumbstick.valueChangedHandler =  { (button, xvalue, yvalue) in self.thumbRstickChangedHandler(xvalue, yvalue) }
			
			controller.extendedGamepad?.leftThumbstickButton?.pressedChangedHandler =  { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_LSTICK, pressed) }
			controller.extendedGamepad?.rightThumbstickButton?.pressedChangedHandler = { (button, value, pressed) in self.buttonChangedHandler(GAMEPAD_BUTTON_RSTICK, pressed) }
		}
			

		
	}
	
	func registerMouseHandler() {
		for mouse in GCMouse.mice() {
			mice.insert(mouse)
			mouse.mouseInput?.leftButton.pressedChangedHandler = { [weak self] (input: GCControllerButtonInput, v: Float, pressed: Bool) in
				// When cursor is free, swallow clicks — don't forward to host.
				// UIKit processes the pointer event normally (icon, menu).
				// Relock happens when the overlay menu closes (onChange handler).
				guard let self = self, self.isPointerLockRequested else { return }
				CParsec.sendMouseClickMessage(MOUSE_L, pressed)
				}
			mouse.mouseInput?.rightButton?.pressedChangedHandler = {(input: GCControllerButtonInput, v: Float, pressed: Bool) in
				CParsec.sendMouseClickMessage(MOUSE_R, pressed)
				}
			mouse.mouseInput?.middleButton?.pressedChangedHandler = {(input: GCControllerButtonInput, v: Float, pressed: Bool) in
				CParsec.sendMouseClickMessage(MOUSE_MIDDLE, pressed)
				}
			mouse.mouseInput?.mouseMovedHandler = { [weak self] (input: GCMouseInput, v: Float, v2: Float) in
				guard let self = self else { return }
				guard self.isPointerLockRequested else { return }

				let dx = CGFloat(v  / 1.25 * SettingsHandler.mouseSensitivity)
				let dy = CGFloat(-v2 / 1.25 * SettingsHandler.mouseSensitivity)
				CParsec.sendMouseDelta(Int32(dx), Int32(dy))
				let bounds = self.viewController.view.bounds
				self.virtualX = min(bounds.width,  max(0, self.virtualX + dx))
				self.virtualY = min(bounds.height, max(0, self.virtualY + dy))
				let pos = CGPoint(x: self.virtualX, y: self.virtualY)

				// Log cursor position every 60 events so the console isn't flooded.
				self.debugEventCount += 1
				if self.debugEventCount % 60 == 0 {
					print("[Cursor] pos=(\(Int(pos.x)),\(Int(pos.y))) zone=\(self.escapeZoneRect) timerActive=\(self.zoneEscapeWork != nil)")
				}

				if !self.escapeZoneRect.isEmpty && self.escapeZoneRect.contains(pos) {
					self.zoneCancelWork?.cancel()
					self.zoneCancelWork = nil
					if self.zoneEscapeWork == nil {
						print("[Zone] ENTERED zone at (\(Int(pos.x)),\(Int(pos.y))) — 3s timer started")
						let work = DispatchWorkItem { [weak self] in
							print("[Zone] FIRED — triggering unlock")
							self?.zoneEscapeWork = nil
							self?.onPointerEscapeEdge?()
						}
						self.zoneEscapeWork = work
						DispatchQueue.main.asyncAfter(deadline: .now() + self.escapeZoneDwellSeconds, execute: work)
					}
				} else if self.zoneEscapeWork != nil && self.zoneCancelWork == nil {
					print("[Zone] exited zone at (\(Int(pos.x)),\(Int(pos.y))) — cancel pending in \(self.escapeZoneCancelDelay)s")
					let cancel = DispatchWorkItem { [weak self] in
						guard let self else { return }
						print("[Zone] cancel confirmed — timer cleared")
						self.zoneCancelWork = nil
						self.zoneEscapeWork?.cancel()
						self.zoneEscapeWork = nil
					}
					self.zoneCancelWork = cancel
					DispatchQueue.main.asyncAfter(deadline: .now() + self.escapeZoneCancelDelay, execute: cancel)
				}
			}
			// GCMouse delivers 1.0 per wheel notch; Parsec uses Windows WHEEL_DELTA (120/notch).
			// parsec.h: "Negative y scrolls up" — default is negated; inverted setting flips sign.
			mouse.mouseInput?.scroll.yAxis.valueChangedHandler = {(axis: GCControllerAxisInput, value: Float) in
				let sign: Float = SettingsHandler.sessionScrollInverted ? 1 : -1
				CParsec.sendWheelMsg(x: 0, y: Int32(value * 24 * sign * SettingsHandler.scrollSensitivity))
			}
			mouse.mouseInput?.scroll.xAxis.valueChangedHandler = {(axis: GCControllerAxisInput, value: Float) in
				CParsec.sendWheelMsg(x: Int32(value * 24 * SettingsHandler.scrollSensitivity), y: 0)
			}
		}
	}

	@objc func didMouseConnectController(_ notification: Notification) {
		self.registerMouseHandler()
		// Re-trigger pointer lock evaluation so iOS captures the mouse for relative delta events.
		viewController.setNeedsUpdateOfPrefersPointerLocked()
	}
	
	@objc func didMouseDisconnectController(_ notification: Notification) {
		let mouse = notification.object as! GCMouse
		mice.remove(mouse)
	}
	
	
	
    @objc func didConnectController(_ notification: Notification) {
        
        //guard controllers.count < maximumControllerCount else { return }
        //let controller = notification.object as! GCController
        self.registerControllerHandler()
    }
	
    @objc func didDisconnectController(_ notification: Notification) {
        
        let controller = notification.object as! GCController
        controllers.remove(controller)
        
        delegate?.inputManager(self, didDisconnect: controller)
		CParsec.sendGameControllerUnplugMessage(controllerId:1)
    }
    
	func ButtonFloatToParsecInt(_ value: Float) -> Int16
	{
	    let newval: Float = (65535.0*value-1.0)/2.0
		return Int16(newval) 
	}
    
    func buttonChangedHandler(_ button: ParsecGamepadButton, _ pressed: Bool) {
        CParsec.sendGameControllerButtonMessage(controllerId:1, button, pressed:pressed)
    }
    
	//func triggerButtonChangedHandler(_ button: ParsecGamepadAxis, _ pressed: Bool) {
        //CParsec.sendGameControllerTriggerButtonMessage(controllerId:1, button, pressed)
    //}
	
    func triggerChangedHandler(_ button:ParsecGamepadAxis, _ value: Float, _ pressed: Bool) {
        CParsec.sendGameControllerAxisMessage(controllerId:1, button, ButtonFloatToParsecInt(value))
    }
    
	
    func thumbLstickChangedHandler(_ xvalue: Float, _ yvalue: Float) {
        CParsec.sendGameControllerAxisMessage(controllerId:1, GAMEPAD_AXIS_LX, ButtonFloatToParsecInt(xvalue))
		CParsec.sendGameControllerAxisMessage(controllerId:1, GAMEPAD_AXIS_LY, ButtonFloatToParsecInt(-yvalue))
		
    }
	
	func thumbRstickChangedHandler(_ xvalue: Float, _ yvalue: Float) {
        CParsec.sendGameControllerAxisMessage(controllerId:1, GAMEPAD_AXIS_RX, ButtonFloatToParsecInt(xvalue))
		CParsec.sendGameControllerAxisMessage(controllerId:1, GAMEPAD_AXIS_RY, ButtonFloatToParsecInt(-yvalue))
    }
    
}

protocol InputManagerDelegate: AnyObject {
    func inputManager(_ manager: GamepadController, didConnect controller: GCController)
    func inputManager(_ manager: GamepadController, didDisconnect controller: GCController)
}
