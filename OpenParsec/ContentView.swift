import SwiftUI

enum ViewType
{
	case login
	case main
	case parsec
	case test
}

struct ContentView:View
{
	@State var curView:ViewType = .login
	#if !os(visionOS)
	@ObservedObject private var externalDisplayManager = ExternalDisplayManager.shared
	#endif

	let defaultTransition = AnyTransition.move(edge:.trailing)

	var body: some View
	{
		ZStack()
		{
			switch curView
			{
				case .login:
					LoginView(self)
				case .main:
					MainView(self)
						.transition(defaultTransition)
				case .parsec:
					#if os(visionOS)
					ParsecViewVisionOS(self)
					#else
					ParsecView(self)
						.environmentObject(externalDisplayManager)
					#endif
				case .test:
					#if !os(visionOS)
					TestView(self)
					#else
					EmptyView()
					#endif
			}
		}
		.onAppear(perform:initApp)
		#if os(visionOS)
		// During streaming use a plain black background (no glass, sharp corners).
		// For login/main restore the glass panel look that .plain window style removes.
		.background(curView == .parsec ? Color.black : Color.clear)
		.glassBackgroundEffect(displayMode: curView == .parsec ? .never : .always)
		#else
		.background(Rectangle().fill(Color.black).edgesIgnoringSafeArea(.all))
		.environmentObject(externalDisplayManager)
		#endif
	}

	func initApp()
	{
		
		// Load prefs
		SettingsHandler.load()

		// Check to see if we have old session data
		if let data = loadFromKeychain(key: GLBDataModel.shared.SessionKeyChainKey)
		{
			let decoder = JSONDecoder()

			print("Retrieved data from keychain: \(data).\nTrying to restore session.")
			NetworkHandler.clinfo = try? decoder.decode(ClientInfo.self, from:data)
			if NetworkHandler.clinfo != nil
			{
				curView = .main
				print("Session restored and moved to the main page.")
			}
			else
			{
				print("Unable to restore session, falling back to login page.")
			}
		}

		print("Initialized")
	}

	func loadFromKeychain(key: String) -> Data?
	{
		let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key, kSecReturnData as String: kCFBooleanTrue!, kSecMatchLimit as String: kSecMatchLimitOne]
		var item: CFTypeRef?
		let status = SecItemCopyMatching(query as CFDictionary, &item)
		guard status == errSecSuccess else
		{
			if status != errSecItemNotFound
			{
				print("Error loading from keychain: \(status)")
			}
			return nil
		}
		guard let data = item as? Data else
		{
			return nil
		}
		return data
	}

	public func setView(_ t:ViewType)
	{
		withAnimation(.easeInOut) { curView = t }
	}
}

struct ContentView_Previews:PreviewProvider
{
	static var previews:some View
	{
		ContentView()
	}
}
