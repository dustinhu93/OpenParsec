import ParsecSDK
import SwiftUI
import CoreGraphics
import MetalKit
#if !os(visionOS)
import GLKit
#endif

class ParsecResolution : Hashable {
	var width : Int
	var height : Int
	var desc : String
	internal init(width: Int, height: Int, desc: String) {
		self.height = height
		self.width = width
		self.desc = desc
	}
	
	public static func == (lhs: ParsecResolution, rhs: ParsecResolution) -> Bool {
		ObjectIdentifier(lhs) == ObjectIdentifier(rhs)
	}

	public func hash(into hasher: inout Hasher) {
		hasher.combine(ObjectIdentifier(self))
	}
	
	static var resolutions = [
		ParsecResolution(width: 0, height: 0, desc: "Host Resolution"),
		ParsecResolution(width: 3480, height: 2160, desc: "Client Resolution"), // will be modified during connection
		ParsecResolution(width: 3480, height: 2160, desc: "3840x2160 (16:9)"),
		ParsecResolution(width: 3480, height: 1600, desc: "3840x1600 (21:9)"),
		ParsecResolution(width: 3440, height: 1440, desc: "3440x1440 (21:9)"),
		ParsecResolution(width: 2560, height: 1600, desc: "2560x1600 (16:10)"),
		ParsecResolution(width: 2560, height: 1440, desc: "2560x1440 (16:9)"),
		ParsecResolution(width: 2560, height: 1080, desc: "2560x1080 (21:9)"),
		ParsecResolution(width: 1920, height: 1200, desc: "1920x1200 (16:10)"),
		ParsecResolution(width: 1920, height: 1080, desc: "1920x1080 (16:9)"),
		ParsecResolution(width: 1680, height: 1050, desc: "1680x1050 (16:10)"),
		ParsecResolution(width: 1600, height: 1200, desc: "1600x1200 (4:3)"),
		ParsecResolution(width: 1366, height: 768, desc: "1366x768 (16:9)"),
		ParsecResolution(width: 1280, height: 1024, desc: "1280x1024 (5:4)"),
		ParsecResolution(width: 1280, height: 800, desc: "1280x800 (16:10)"),
		ParsecResolution(width: 1280, height: 720, desc: "1280x720 (16:9)"),
		ParsecResolution(width: 1024, height: 768, desc: "1024x768 (4:3)"),
	]
	static var bitrates = [3, 5, 7, 10, 15, 20, 25, 30, 35, 40, 45, 50]
}


struct MouseInfo {
	var pngCursor:Bool = false
	var mouseX:Int32 = 1
	var mouseY:Int32 = 1
	var cursorWidth = 0
	var cursorHeight = 0
	var cursorHotX = 0
	var cursorHotY = 0
	var cursorImg: CGImage?
	var cursorHidden = false
	var mousePositionRelative = false
}

protocol ParsecService {
	var clientWidth: Float { get }
	var clientHeight: Float { get }
	var hostWidth: Float { get }
	var hostHeight: Float { get }
	var mouseInfo: MouseInfo { get }
	
	func connect(_ peerID: String) -> ParsecStatus
	func disconnect()
	func getStatus() -> ParsecStatus
	func getStatusEx(_ pcs: inout ParsecClientStatus) -> ParsecStatus
	func setFrame(_ width: CGFloat, _ height: CGFloat, _ scale: CGFloat)
	func renderGLFrame(timeout: UInt32)
	@discardableResult func renderMetalFrame(commandQueue: inout MTLCommandQueue, texturePtr: inout UnsafeMutableRawPointer?, timeout: UInt32) -> ParsecStatus
	func setMuted(_ muted: Bool)
	func applyConfig()
	func sendMouseMessage(_ button: ParsecMouseButton, _ x: Int32, _ y: Int32, _ pressed: Bool)
	func sendMouseClickMessage(_ button: ParsecMouseButton, _ pressed: Bool)
	func sendMouseDelta(_ dx: Int32, _ dy: Int32)
	func sendMousePosition(_ x: Int32, _ y: Int32)
	func sendKeyboardMessage(event: KeyBoardKeyEvent)
	func sendVirtualKeyboardInput(text: String)
	func sendVirtualKeyboardInput(text: String, isOn: Bool)
	func sendGameControllerButtonMessage(controllerId: UInt32, _ button: ParsecGamepadButton, pressed: Bool)
	func sendGameControllerAxisMessage(controllerId: UInt32, _ button: ParsecGamepadAxis, _ value: Int16)
	func sendGameControllerUnplugMessage(controllerId: UInt32)
	func sendWheelMsg(x: Int32, y: Int32)
	func sendUserData(type: ParsecUserDataType, message: Data)
	func updateHostVideoConfig()
	func sendRawKeycode(_ code: UInt32, isOn: Bool)
}

class CParsec
{
	public static var hostWidth:Float {
		return parsecImpl.hostWidth
	}
	public static var hostHeight:Float {
		return parsecImpl.hostHeight
	}
	
	public static var clientWidth:Float {
		return parsecImpl.clientWidth
	}
	public static var clientHeight:Float {
		return parsecImpl.clientHeight
	}

	public static var mouseInfo: MouseInfo {
		return parsecImpl.mouseInfo
	}

	public static var mousePollingHz: Int {
		return (parsecImpl as? ParsecSDKBridge)?.mousePollingHz ?? 0
	}

	// Returns the cursor position interpolated between the last two hardware events.
	// Pass CACurrentMediaTime() as `now`. Falls back to the raw position when no
	// movement has been received yet or the hardware interval is unknown.
	public static func interpolatedMousePosition(at now: Double) -> (x: CGFloat, y: CGFloat) {
		guard let bridge = parsecImpl as? ParsecSDKBridge, bridge.mouseEventTimestamp > 0 else {
			let info = parsecImpl.mouseInfo
			return (CGFloat(info.mouseX), CGFloat(info.mouseY))
		}
		let hz = bridge.mousePollingHz > 0 ? Double(bridge.mousePollingHz) : 45.0
		let interval = 1.0 / hz
		let alpha = min((now - bridge.mouseEventTimestamp) / interval, 1.0)
		let x = CGFloat(bridge.prevMouseX) + alpha * CGFloat(bridge.mouseInfo.mouseX - bridge.prevMouseX)
		let y = CGFloat(bridge.prevMouseY) + alpha * CGFloat(bridge.mouseInfo.mouseY - bridge.prevMouseY)
		return (x, y)
	}

	static var parsecImpl: ParsecService!

	static func initialize()
	{
		parsecImpl = ParsecSDKBridge()
	}

	static func destroy()
	{
		
	}

	static func connect(_ peerID:String) -> ParsecStatus
	{
		parsecImpl.connect(peerID)
	}

	static func disconnect()
	{
		parsecImpl.disconnect()
	}

	static func getStatus() -> ParsecStatus
	{
		return parsecImpl.getStatus()
	}

    static func getStatusEx(_ pcs:inout ParsecClientStatus) -> ParsecStatus
	{
		return parsecImpl.getStatusEx(&pcs)
	}
	
	static func setFrame(_ width:CGFloat, _ height:CGFloat, _ scale:CGFloat )
	{
		parsecImpl.setFrame(width, height, scale)
	}

	static func renderGLFrame(timeout:UInt32 = 16) // timeout in ms, 16 == 60 FPS, 8 == 120 FPS, etc.
	{
		parsecImpl.renderGLFrame(timeout: timeout)
	}

	@discardableResult
	static func renderMetalFrame(commandQueue: inout MTLCommandQueue, texturePtr: inout UnsafeMutableRawPointer?, timeout: UInt32 = 16) -> ParsecStatus {
		return parsecImpl.renderMetalFrame(commandQueue: &commandQueue, texturePtr: &texturePtr, timeout: timeout)
	}

#if os(visionOS)
    @discardableResult
    static func pollVideoFrame(timeout: UInt32 = 16, _ handler: @escaping (ParsecFrame, UnsafeRawPointer) -> Void) -> ParsecStatus {
        return (parsecImpl as! ParsecSDKBridge).pollVideoFrame(timeout: timeout, handler)
    }
#endif
	
	static func setMuted(_ muted:Bool)
	{
		parsecImpl.setMuted(muted)
	}
	
	static func applyConfig()
	{
		parsecImpl.applyConfig()
	}
	
	static func updateHostVideoConfig() {
		parsecImpl.updateHostVideoConfig()
	}

	/// Marks the initial resolution as already set, preventing the first
	/// host video-config reply from overwriting the desired session values.
	static func markResolutionSet() {
		(parsecImpl as? ParsecSDKBridge)?.didSetResolution = true
	}

	static func sendMouseMessage(_ button:ParsecMouseButton, _ x:Int32, _ y:Int32, _ pressed:Bool)
	{
		parsecImpl.sendMouseMessage(button, x, y, pressed)
	}
	
	static func sendMouseClickMessage(_ button:ParsecMouseButton, _ pressed:Bool) {
		parsecImpl.sendMouseClickMessage(button, pressed)
	}
	
	static func sendMouseDelta(_ dx: Int32, _ dy: Int32) {
		parsecImpl.sendMouseDelta(dx, dy)
	}

	static func sendMouseDeltaFloat(_ dx: Float, _ dy: Float) {
		(parsecImpl as? ParsecSDKBridge)?.sendMouseDeltaFloat(dx, dy)
	}

	static func sendMousePosition(_ x:Int32, _ y:Int32)
	{
		parsecImpl.sendMousePosition(x, y)
	}

	static func sendKeyboardMessage(event:KeyBoardKeyEvent)
	{
		parsecImpl.sendKeyboardMessage(event: event)
	}
	
	static func sendVirtualKeyboardInput(text: String) {
		parsecImpl.sendVirtualKeyboardInput(text: text)
	}
	
	static func sendVirtualKeyboardInput(text: String, isOn: Bool) {
		parsecImpl.sendVirtualKeyboardInput(text: text, isOn: isOn)
	}
	
	static func sendGameControllerButtonMessage(controllerId:UInt32, _ button:ParsecGamepadButton, pressed:Bool)
	{
		parsecImpl.sendGameControllerButtonMessage(controllerId: controllerId, button, pressed: pressed)
	}
	
	
	static func sendGameControllerAxisMessage(controllerId:UInt32, _ button:ParsecGamepadAxis, _ value: Int16)
	{
		parsecImpl.sendGameControllerAxisMessage(controllerId: controllerId, button, value)
	}
	
	static func sendGameControllerUnplugMessage(controllerId:UInt32)
	{
		parsecImpl.sendGameControllerUnplugMessage(controllerId: controllerId)
	}
	
	static func sendWheelMsg(x: Int32, y: Int32) {
		parsecImpl.sendWheelMsg(x: x, y: y)
	}
	
	static func sendUserData(type: ParsecUserDataType, message: Data) {
		parsecImpl.sendUserData(type: type, message: message)
	}

	static func sendRawKeycode(_ code: UInt32, isOn: Bool) {
		parsecImpl.sendRawKeycode(code, isOn: isOn)
	}

	static func getImpl() -> ParsecService {
		return parsecImpl
	}
}
