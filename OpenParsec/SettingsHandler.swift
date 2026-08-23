import Foundation

struct SettingsHandler
{
	//public static var renderer:RendererType = .opengl
	public static var resolution : ParsecResolution = ParsecResolution.resolutions[1]
	public static var decoder:DecoderPref = .h264
	public static var cursorMode:CursorMode = .touchpad
	public static var cursorScale:Float = 0.5
	public static var mouseSensitivity : Float = 1.0
	public static var scrollSensitivity: Float = 1.0
	public static var noOverlay:Bool = false
	public static var hideStatusBar:Bool = true
	public static var rightClickPosition:RightClickPosition = .firstFinger

	// The peer ID of the host currently connected (or most recently connected).
	// Set by MainView before connecting so per-host settings can be saved on exit.
	public static var currentHostPeerID: String? = nil

	// MARK: - Per-host settings

	private static func hostSettingsKey(_ peerID: String) -> String {
		return "hostSettings_\(peerID)"
	}

	// MARK: - Overlay/session settings (saved per-host separately from app settings)
	// These mirror DataManager.model values and are persisted when disconnecting.
	public static var sessionResolutionX: Int = 0
	public static var sessionResolutionY: Int = 0
	public static var sessionBitrate: Int = 0
	public static var sessionConstantFps: Bool = false
	public static var sessionMuted: Bool = false
	public static var sessionScrollInverted: Bool = false

	/// Saves the current overlay/session settings as the per-host defaults for the given peer.
	public static func saveForHost(_ peerID: String) {
		let dict: [String: Any] = [
			"sessionResolutionX": sessionResolutionX,
			"sessionResolutionY": sessionResolutionY,
			"sessionBitrate": sessionBitrate,
			"sessionConstantFps": sessionConstantFps,
			"sessionMuted": sessionMuted,
			"sessionScrollInverted": sessionScrollInverted
		]
		UserDefaults.standard.set(dict, forKey: hostSettingsKey(peerID))
	}

	/// Loads the per-host overlay/session settings for the given peer.
	public static func loadForHost(_ peerID: String) {
		guard let dict = UserDefaults.standard.dictionary(forKey: hostSettingsKey(peerID)) else { return }
		if let v = dict["sessionResolutionX"] as? Int { sessionResolutionX = v }
		if let v = dict["sessionResolutionY"] as? Int { sessionResolutionY = v }
		if let v = dict["sessionBitrate"] as? Int { sessionBitrate = v }
		if let v = dict["sessionConstantFps"] as? Bool { sessionConstantFps = v }
		if let v = dict["sessionMuted"] as? Bool { sessionMuted = v }
		if let v = dict["sessionScrollInverted"] as? Bool { sessionScrollInverted = v }
	}

	public static func load()
	{
		//if UserDefaults.standard.exists(forKey:"renderer")
		//	{ renderer = RendererType(rawValue:UserDefaults.standard.integer(forKey:"renderer"))! }
		if UserDefaults.standard.exists(forKey:"decoder")
			{ decoder = DecoderPref(rawValue:UserDefaults.standard.integer(forKey:"decoder"))! }
		if UserDefaults.standard.exists(forKey:"cursorMode")
			{ cursorMode = CursorMode(rawValue:UserDefaults.standard.integer(forKey:"cursorMode"))! }
		if UserDefaults.standard.exists(forKey:"rightClickPosition")
			{ rightClickPosition = RightClickPosition(rawValue:UserDefaults.standard.integer(forKey:"rightClickPosition"))! }
		if UserDefaults.standard.exists(forKey:"cursorScale")
			{ cursorScale = UserDefaults.standard.float(forKey:"cursorScale") }
		if UserDefaults.standard.exists(forKey:"mouseSensitivity")
		{ mouseSensitivity = UserDefaults.standard.float(forKey:"mouseSensitivity") }
		if UserDefaults.standard.exists(forKey:"scrollSensitivity")
		{ scrollSensitivity = UserDefaults.standard.float(forKey:"scrollSensitivity") }
		if UserDefaults.standard.exists(forKey:"noOverlay")
			{ noOverlay = UserDefaults.standard.bool(forKey:"noOverlay") }
		if UserDefaults.standard.exists(forKey:"hideStatusBar")
		{ hideStatusBar = UserDefaults.standard.bool(forKey:"hideStatusBar") }
		
		if UserDefaults.standard.exists(forKey:"resolution") {
			for res in ParsecResolution.resolutions {
				if res.desc == UserDefaults.standard.string(forKey: "resolution") {
					resolution = res
					break
				}
			}
		}
	}
	
	public static func save()
	{
		//UserDefaults.standard.set(renderer.rawValue, forKey:"renderer")
		UserDefaults.standard.set(decoder.rawValue, forKey:"decoder")
		UserDefaults.standard.set(cursorMode.rawValue, forKey:"cursorMode")
		UserDefaults.standard.set(rightClickPosition.rawValue, forKey:"rightClickPosition")
		UserDefaults.standard.set(cursorScale, forKey:"cursorScale")
		UserDefaults.standard.set(mouseSensitivity, forKey: "mouseSensitivity")
		UserDefaults.standard.set(scrollSensitivity, forKey: "scrollSensitivity")
		UserDefaults.standard.set(noOverlay, forKey:"noOverlay")
		UserDefaults.standard.set(resolution.desc, forKey:"resolution")
		UserDefaults.standard.set(hideStatusBar, forKey: "hideStatusBar")
	}
}

extension UserDefaults
{
	/**
	 * Checks if a specified key exists within this UserDefaults.
	 */
	func exists(forKey:String) -> Bool
	{
		return object(forKey:forKey) != nil
	}
}
