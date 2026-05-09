#if os(visionOS)
import GameController
import ParsecSDK

class GamepadControllerVisionOS: ObservableObject {
    private(set) var controllers = Set<GCController>()
    private(set) var mice = Set<GCMouse>()

    // Called on main thread when a left-click arrives while pointer is unlocked.
    // The triggering click is consumed (not forwarded to Parsec).
    var onFirstClickWhenUnlocked: (() -> Void)?
    private var suppressNextLeftUp = false

    // Software key-repeat state (GCKeyboard doesn't generate OS repeat events).
    private var heldKeys = Set<UInt32>()
    private var keyRepeatTimers: [UInt32: Timer] = [:]
    private let keyRepeatDelay: TimeInterval = 0.45
    private let keyRepeatInterval: TimeInterval = 0.030

    func setup() {
        NotificationCenter.default.addObserver(self, selector: #selector(didConnectController),
            name: .GCControllerDidConnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(didDisconnectController),
            name: .GCControllerDidDisconnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(didMouseConnect),
            name: .GCMouseDidConnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(didMouseDisconnect),
            name: .GCMouseDidDisconnect, object: nil)

        GCController.startWirelessControllerDiscovery {}
        registerControllerHandler()
        registerMouseHandler()
        registerKeyboardHandler()
    }

    func registerControllerHandler() {
        for controller in GCController.controllers() {
            controllers.insert(controller)
            if controllers.count > 1 { break }

            controller.extendedGamepad?.dpad.left.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_DPAD_LEFT, pressed) }
            controller.extendedGamepad?.dpad.right.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_DPAD_RIGHT, pressed) }
            controller.extendedGamepad?.dpad.up.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_DPAD_UP, pressed) }
            controller.extendedGamepad?.dpad.down.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_DPAD_DOWN, pressed) }
            controller.extendedGamepad?.buttonA.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_A, pressed) }
            controller.extendedGamepad?.buttonB.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_B, pressed) }
            controller.extendedGamepad?.buttonX.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_X, pressed) }
            controller.extendedGamepad?.buttonY.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_Y, pressed) }
            controller.extendedGamepad?.buttonOptions?.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_BACK, pressed) }
            controller.extendedGamepad?.buttonMenu.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_START, pressed) }
            controller.extendedGamepad?.leftShoulder.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_LSHOULDER, pressed) }
            controller.extendedGamepad?.rightShoulder.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_RSHOULDER, pressed) }
            controller.extendedGamepad?.leftTrigger.valueChangedHandler = { _, value, _ in self.triggerChanged(GAMEPAD_AXIS_TRIGGERL, value) }
            controller.extendedGamepad?.rightTrigger.valueChangedHandler = { _, value, _ in self.triggerChanged(GAMEPAD_AXIS_TRIGGERR, value) }
            controller.extendedGamepad?.leftThumbstick.valueChangedHandler = { _, x, y in self.thumbLChanged(x, y) }
            controller.extendedGamepad?.rightThumbstick.valueChangedHandler = { _, x, y in self.thumbRChanged(x, y) }
            controller.extendedGamepad?.leftThumbstickButton?.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_LSTICK, pressed) }
            controller.extendedGamepad?.rightThumbstickButton?.pressedChangedHandler = { _, _, pressed in self.buttonChanged(GAMEPAD_BUTTON_RSTICK, pressed) }
        }
    }

    // GCKeyCode rawValue == USB HID keyboard usage code == Parsec keycode.
    // Re-calling this is safe and cheap; it covers late keyboard connections.
    func registerKeyboardHandler() {
        GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = { [weak self] _, _, keyCode, pressed in
            self?.sendKey(UInt32(keyCode.rawValue), isOn: pressed)
        }
    }

    // Sends a raw keycode and manages software key-repeat timers.
    // GCKeyboard only fires on state changes; repeats are generated here.
    private func sendKey(_ code: UInt32, isOn: Bool) {
        CParsec.sendRawKeycode(code, isOn: isOn)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if isOn {
                guard !self.heldKeys.contains(code) else { return }
                self.heldKeys.insert(code)
                self.keyRepeatTimers[code]?.invalidate()
                let delay = Timer.scheduledTimer(withTimeInterval: self.keyRepeatDelay, repeats: false) { [weak self] _ in
                    self?.startKeyRepeat(for: code)
                }
                RunLoop.main.add(delay, forMode: .common)
                self.keyRepeatTimers[code] = delay
            } else {
                self.heldKeys.remove(code)
                self.keyRepeatTimers[code]?.invalidate()
                self.keyRepeatTimers.removeValue(forKey: code)
            }
        }
    }

    private func startKeyRepeat(for code: UInt32) {
        guard heldKeys.contains(code) else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: keyRepeatInterval, repeats: true) { [weak self] _ in
            guard let self, self.heldKeys.contains(code) else { return }
            CParsec.sendRawKeycode(code, isOn: true)
        }
        RunLoop.main.add(timer, forMode: .common)
        keyRepeatTimers[code] = timer
    }

    func registerMouseHandler() {
        for mouse in GCMouse.mice() {
            mice.insert(mouse)
            mouse.mouseInput?.leftButton.pressedChangedHandler = { [weak self] _, _, pressed in
                guard let self else { return }
                if pressed && !PointerLock.isLocked {
                    self.suppressNextLeftUp = true
                    DispatchQueue.main.async { self.onFirstClickWhenUnlocked?() }
                    return
                }
                if !pressed && self.suppressNextLeftUp {
                    self.suppressNextLeftUp = false
                    return
                }
                CParsec.sendMouseClickMessage(MOUSE_L, pressed)
            }
            mouse.mouseInput?.rightButton?.pressedChangedHandler = { _, _, pressed in
                CParsec.sendMouseClickMessage(MOUSE_R, pressed)
            }
            mouse.mouseInput?.middleButton?.pressedChangedHandler = { _, _, pressed in
                CParsec.sendMouseClickMessage(MOUSE_MIDDLE, pressed)
            }
            mouse.mouseInput?.mouseMovedHandler = { _, v, v2 in
                guard PointerLock.isLocked else { return }
                CParsec.sendMouseDelta(Int32(v / 1.25 * SettingsHandler.mouseSensitivity),
                                       Int32(-v2 / 1.25 * SettingsHandler.mouseSensitivity))
                // Re-assert pointer lock on every move event — races against visionOS
                // dropping the lock. GCMouse callbacks may be on a background thread.
                DispatchQueue.main.async {
                    if let vc = ParsecPointerCaptureVC.current {
                        if !vc.isFirstResponder { vc.becomeFirstResponder() }
                        vc.setNeedsUpdateOfPrefersPointerLocked()
                    }
                }
            }
            mouse.mouseInput?.scroll.yAxis.valueChangedHandler = { _, value in
                let dir: Float = SettingsHandler.reverseScrollWheel ? -1 : 1
                let v = Int32((value * 5 * dir).rounded())
                if v != 0 { CParsec.sendWheelMsg(x: 0, y: v) }
            }
            mouse.mouseInput?.scroll.xAxis.valueChangedHandler = { _, value in
                let dir: Float = SettingsHandler.reverseScrollWheel ? -1 : 1
                let v = Int32((value * 5 * dir).rounded())
                if v != 0 { CParsec.sendWheelMsg(x: v, y: 0) }
            }
        }
    }

    @objc func didConnectController(_ notification: Notification) {
        registerControllerHandler()
        registerKeyboardHandler()
    }
    @objc func didDisconnectController(_ notification: Notification) {
        let c = notification.object as! GCController
        controllers.remove(c)
        CParsec.sendGameControllerUnplugMessage(controllerId: 1)
    }
    @objc func didMouseConnect(_ notification: Notification) {
        registerMouseHandler()
        registerKeyboardHandler()
    }
    @objc func didMouseDisconnect(_ notification: Notification) {
        let m = notification.object as! GCMouse
        mice.remove(m)
    }

    private func buttonFloatToParsecInt(_ value: Float) -> Int16 {
        Int16((65535.0 * value - 1.0) / 2.0)
    }

    private func buttonChanged(_ button: ParsecGamepadButton, _ pressed: Bool) {
        CParsec.sendGameControllerButtonMessage(controllerId: 1, button, pressed: pressed)
    }

    private func triggerChanged(_ axis: ParsecGamepadAxis, _ value: Float) {
        CParsec.sendGameControllerAxisMessage(controllerId: 1, axis, buttonFloatToParsecInt(value))
    }

    private func thumbLChanged(_ x: Float, _ y: Float) {
        CParsec.sendGameControllerAxisMessage(controllerId: 1, GAMEPAD_AXIS_LX, buttonFloatToParsecInt(x))
        CParsec.sendGameControllerAxisMessage(controllerId: 1, GAMEPAD_AXIS_LY, buttonFloatToParsecInt(-y))
    }

    private func thumbRChanged(_ x: Float, _ y: Float) {
        CParsec.sendGameControllerAxisMessage(controllerId: 1, GAMEPAD_AXIS_RX, buttonFloatToParsecInt(x))
        CParsec.sendGameControllerAxisMessage(controllerId: 1, GAMEPAD_AXIS_RY, buttonFloatToParsecInt(-y))
    }
}
#endif
