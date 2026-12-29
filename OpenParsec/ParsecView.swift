import SwiftUI
import ParsecSDK
import Foundation

struct ParsecStatusBar : View {
	@Binding var showMenu : Bool
	@Binding var metricInfo: String
	@Binding var showDCAlert:Bool
	@Binding var DCAlertText:String
	let timer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()
	
	var body: some View {
		if showMenu
		{
			VStack()
			{
				Text(metricInfo)
					.frame(minWidth:200, maxWidth:.infinity, maxHeight:20)
					.multilineTextAlignment(.leading)
					.font(.system(size: 10))
					.lineSpacing(20)
					.lineLimit(nil)
			}
			.background(Rectangle().fill(Color("BackgroundPrompt").opacity(0.75)))
			.foregroundColor(Color("Foreground"))
			.frame(maxHeight: .infinity, alignment: .top)
			.zIndex(1)
			.edgesIgnoringSafeArea(.all)

		}
		EmptyView()
			.onReceive(timer) { p in
				poll()
			}
	}
	
	func poll()
	{
		if showDCAlert
		{
			return
		}
		
		var pcs = ParsecClientStatus()
		let status = CParsec.getStatusEx(&pcs)
		
		if status != PARSEC_OK
		{
			DCAlertText = "Disconnected (code \(status.rawValue))"
			showDCAlert = true
			return
		}

		// Always update metricInfo so both the status bar and the external overlay can read it.
		let str = String.fromBuffer(&pcs.decoder.0.name.0, length:16)
		metricInfo = "Decode \(String(format:"%.2f", pcs.`self`.metrics.0.decodeLatency))ms    Encode \(String(format:"%.2f", pcs.`self`.metrics.0.encodeLatency))ms    Network \(String(format:"%.2f", pcs.`self`.metrics.0.networkLatency))ms    Bitrate \(String(format:"%.2f", pcs.`self`.metrics.0.bitrate))Mbps    \(pcs.decoder.0.h265 ? "H265" : "H264") \(pcs.decoder.0.width)x\(pcs.decoder.0.height) \(pcs.decoder.0.color444 ? "4:4:4" : "4:2:0") \(str)"
	}
}

struct ParsecView:View
{
	var controller:ContentView?
	@EnvironmentObject var externalDisplayManager: ExternalDisplayManager
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass

	// True only when the app occupies the full screen width (not Split View).
	private var isFullScreen: Bool { horizontalSizeClass != .compact }

	@State var showDCAlert:Bool = false
	@State var DCAlertText:String = "Disconnected (reason unknown)"
	@State var metricInfo:String = "Loading..."
	
	@State var hideOverlay:Bool = false
	@State var showMenu:Bool = false
	@State var mirrorOnInternal:Bool = false
	@State var cursorLocked:Bool = true
	// Mirrors ParsecViewController.isPointerEffectivelyLocked, updated via onPointerLockChanged.
	// While true, the overlay is non-interactive so locked-cursor clicks cannot hit the icon.
	// Starts false: on iPhone or touch-only devices the cursor is never captured, and the
	// icon must stay tappable with a finger.
	@State private var isPointerLocked: Bool = false

	// True for 1s after zone-dwell fires. Prevents the spurious showMenu toggle that iOS
	// generates (pointer-lock-release event bypasses allowsHitTesting) from relocking.
	@State private var suppressShowMenuRelock = false

	@State var scrollSensitivity: Float = SettingsHandler.scrollSensitivity
	@State var scrollInverted:Bool = false
	@State var muted:Bool = false
	@State var preferH265:Bool = true
	@State var constantFps = false
	
	@State var resolutions : [ParsecResolution]
	@State var bitrates : [Int]
	
	var parsecViewController : ParsecViewController!
	
	init(_ controller:ContentView?)
	{
		self.controller = controller
		parsecViewController = ParsecViewController()
		_resolutions = State(initialValue: ParsecResolution.resolutions)
		_bitrates = State(initialValue: ParsecResolution.bitrates)
	}

	var body:some View
	{
		ZStack()
		{
			// Always keep parsecViewController in the hierarchy so its gesture recognizers
			// remain active — this lets the internal display act as a trackpad when an
			// external display is connected.
			UIViewControllerWrapper(self.parsecViewController)
				.zIndex(1)
				.prefersPersistentSystemOverlaysHidden()

			if externalDisplayManager.isExternalDisplayConnected && !mirrorOnInternal {
				// Status overlay shown on the internal screen when feed is on external display.
				// allowsHitTesting(false) passes all touches through to parsecViewController.
				ExternalActiveOverlay(metricInfo: metricInfo)
					.zIndex(2)
					.allowsHitTesting(false)

				// Keyboard button — tappable on top of the non-interactive overlay.
				VStack {
					Spacer()
					HStack {
						Spacer()
						Button(action: { parsecViewController.showKeyboard() }) {
							Image(systemName: "keyboard")
								.font(.system(size: 22))
								.foregroundColor(.white.opacity(0.8))
								.padding(16)
								.background(Color.white.opacity(0.12))
								.clipShape(Circle())
						}
						.padding(.trailing, 24)
						.padding(.bottom, 32)
					}
				}
				.zIndex(3)
			}
			
			ParsecStatusBar(showMenu: $showMenu, metricInfo: $metricInfo, showDCAlert: $showDCAlert, DCAlertText: $DCAlertText)

			// Full-screen tap-to-dismiss layer. Sits above the stream (zIndex 1) but below
			// the menu panel (zIndex 2), so tapping anywhere outside the menu panel closes it.
			if showMenu {
				Color.clear
					.contentShape(Rectangle())
					.onTapGesture { showMenu = false }
					.zIndex(1.5)
					.edgesIgnoringSafeArea(.all)
			}

			VStack(spacing: 0)
			{
				// When the external display status overlay is shown, its two header rows
				// occupy the top ~84pt. Push the icon below them to avoid overlap.
				if externalDisplayManager.isExternalDisplayConnected && !mirrorOnInternal {
					Spacer().frame(height: 84)
				}
				if !hideOverlay
				{
					HStack()
					{
						Button(action:{
							if showMenu {
								showMenu = false
							} else {
								showMenu = true
								getHostUserData()
							}
						})
						{
							Image("IconTransparent")
								.resizable()
								.aspectRatio(contentMode: .fit)
								.frame(width:48, height:48)
								.background(Rectangle().fill(Color("BackgroundPrompt").opacity(showMenu ? 0.75 : 1)))
								.cornerRadius(8)
								.opacity(showMenu ? 1 : 0.25)
						}
						.padding()
						.edgesIgnoringSafeArea(.all)
						Spacer()
					}
					.allowsHitTesting(!isPointerLocked)
				}
				if showMenu
				{
					HStack()
					{
						VStack(spacing:3)
						{
							Button(action: toggleCursorLock)
							{
								Text("Cursor: \(cursorLocked ? "Locked" : "Free")  ⌘⌥L")
									.padding(8)
									.frame(maxWidth:.infinity)
									.multilineTextAlignment(.center)
							}
							Button(action:disableOverlay)
							{
								Text("Hide Overlay")
									.padding(8)
									.frame(maxWidth:.infinity)
									.multilineTextAlignment(.center)
							}
							Button(action:toggleMute)
							{
								Text("Sound: \(muted ? "OFF" : "ON")")
									.padding(8)
									.frame(maxWidth:.infinity)
									.multilineTextAlignment(.center)
							}
							Button(action:toggleScrollDirection)
							{
								Text("Scroll: \(scrollInverted ? "Inverted" : "Natural")")
									.padding(8)
									.frame(maxWidth:.infinity)
									.multilineTextAlignment(.center)
							}
							Menu() {
								ForEach([0.25, 0.5, 0.75, 1.0, 1.5, 2.0] as [Float], id: \.self) { v in
									Button(v == 1.0 ? "1.0x (Default)" : "\(v)x") {
										changeScrollSensitivity(v)
									}
								}
							} label: {
								Text("Scroll Speed: \(scrollSensitivity == 1.0 ? "1.0x" : String(format: "%.2gx", scrollSensitivity))")
									.padding(8)
									.frame(maxWidth:.infinity)
									.multilineTextAlignment(.center)
							}
							Menu() {
								ForEach(resolutions, id: \.self) { resolution in
									Button(resolution.desc) {
										changeResolution(res: resolution)
									}
								}
							} label: {
								Text("Resolution")
									.padding(8)
									.frame(maxWidth:.infinity)
									.multilineTextAlignment(.center)
							}
							Menu() {
								ForEach(bitrates, id: \.self) { bitrate in
									Button("\(bitrate) Mbps") {
										changeBitRate(bitrate: bitrate)
									}
								}
							} label: {
								Text("Bitrate")
									.padding(8)
									.frame(maxWidth:.infinity)
									.multilineTextAlignment(.center)
							}
							if (DataManager.model.displayConfigs.count > 1) {
								Menu() {
									Button("Auto") {
										changeDisplay(displayId: "none")
									}
									ForEach(DataManager.model.displayConfigs, id: \.self) { config in
										Button("\(config.name) \(config.adapterName)") {
											changeDisplay(displayId: config.id)
										}
									}
								} label: {
									Text("Switch Display")
										.padding(8)
										.frame(maxWidth:.infinity)
										.multilineTextAlignment(.center)
								}
							}

							if externalDisplayManager.isExternalDisplayConnected {
								Button(action: { mirrorOnInternal.toggle() })
								{
									Text("Internal: \(mirrorOnInternal ? "Stream" : "Trackpad")")
										.padding(8)
										.frame(maxWidth:.infinity)
										.multilineTextAlignment(.center)
								}
							}
							Button(action:toggleConstantFps)
							{
								Text("Constant FPS: \(constantFps ? "ON" : "OFF")")
									.padding(8)
									.frame(maxWidth:.infinity)
									.multilineTextAlignment(.center)
							}
							Rectangle()
								.fill(Color("Foreground"))
								.opacity(0.25)
								.frame(height:1)
							Button(action:disconnect)
							{
								Text("Disconnect")
									.foregroundColor(.red)
									.padding(8)
									.frame(maxWidth:.infinity)
									.multilineTextAlignment(.center)
							}
						}
						.background(Rectangle().fill(Color("BackgroundPrompt").opacity(0.75)))
						.foregroundColor(Color("Foreground"))
						.frame(maxWidth:175)
						.cornerRadius(8)
						.padding(.horizontal)
						Spacer()
					}
				}
				Spacer()
			}
			.zIndex(2)
		}
		.statusBarHidden(SettingsHandler.hideStatusBar)
		.alert(isPresented:$showDCAlert)
		{
			Alert(title:Text(DCAlertText), dismissButton:.default(Text("Close"), action:disconnect))
		}
		.onAppear(perform:post)
		.onChange(of: showMenu) { menuVisible in
			// Release pointer lock while the overlay menu is open so the cursor
			// is free to interact with the menu buttons. Re-lock when closed.
			// isPointerLocked is updated reactively via onPointerLockChanged.
			if !menuVisible && cursorLocked && !suppressShowMenuRelock {
				parsecViewController.setPointerLockPreferred(true)
			} else if menuVisible {
				parsecViewController.setPointerLockPreferred(false)
			}
		}
		.onChange(of: externalDisplayManager.isWindowed) { windowed in
			// Pointer lock is not granted by iPadOS in Stage Manager / Split View.
			// Release lock when entering windowed mode so the cursor is visible
			// and the user understands the state. Re-acquire when returning to full-screen.
			if windowed {
				parsecViewController.setPointerLockPreferred(false)
			} else if cursorLocked {
				parsecViewController.setPointerLockPreferred(true)
			}
		}
		.edgesIgnoringSafeArea(.all)
	}
	
	func post()
	{
		// Keep isPointerLocked in sync with the VC's lock state so the overlay
		// is non-interactive whenever the cursor is captured.
		//
		// When unlocking, delay the SwiftUI update by 350ms so the icon stays
		// non-interactive long enough to absorb the synthetic UIKit pointer event
		// that iOS generates on pointer-lock release. Without this delay, the icon
		// receives a spurious tap immediately after zone-dwell fires, which toggles
		// showMenu and then triggers an immediate relock via onChange(showMenu).
		let lockBinding = $isPointerLocked
		let suppressBinding = $suppressShowMenuRelock
		var unlockDelayWork: DispatchWorkItem? = nil
		parsecViewController.onPointerLockChanged = { locked in
			if locked {
				// Relock: cancel any pending unlock delay and apply immediately.
				unlockDelayWork?.cancel()
				unlockDelayWork = nil
				DispatchQueue.main.async { lockBinding.wrappedValue = true }
			} else {
				// Unlock: suppress showMenu-triggered relocks for 1s to absorb the
				// spurious icon tap that iOS synthesises on pointer-lock release.
				suppressBinding.wrappedValue = true
				DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
					suppressBinding.wrappedValue = false
				}
				// Also delay the visual unlock so the icon stays non-interactive
				// during the suppress window.
				unlockDelayWork?.cancel()
				let work = DispatchWorkItem { lockBinding.wrappedValue = false }
				unlockDelayWork = work
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
			}
		}
		// Initial sync: the view controller may not be locked (or even in a window) yet.
		lockBinding.wrappedValue = parsecViewController.syncPointerLockState()

		CParsec.applyConfig()

		muted = SettingsHandler.sessionMuted
		CParsec.setMuted(muted)

		scrollInverted = SettingsHandler.sessionScrollInverted

		configureDisplayResolution()
		getHostUserData()

		// Restore last session's overlay settings after requesting host data.
		// Pre-mark resolution as set so the host's video-config reply does not
		// overwrite our desired values when it arrives asynchronously.
		let hasSessionResolution = SettingsHandler.sessionResolutionX > 0 && SettingsHandler.sessionResolutionY > 0
		let hasSessionBitrate = SettingsHandler.sessionBitrate > 0
		if hasSessionResolution || hasSessionBitrate || SettingsHandler.sessionConstantFps {
			CParsec.markResolutionSet()
			if hasSessionResolution {
				DataManager.model.resolutionX = SettingsHandler.sessionResolutionX
				DataManager.model.resolutionY = SettingsHandler.sessionResolutionY
			}
			if hasSessionBitrate {
				DataManager.model.bitrate = SettingsHandler.sessionBitrate
			}
			if SettingsHandler.sessionConstantFps {
				DataManager.model.constantFps = true
				constantFps = true
			}
			CParsec.updateHostVideoConfig()
		}

		hideOverlay = SettingsHandler.noOverlay
		if SettingsHandler.noOverlay {
			parsecViewController.setEscapeZone(.zero)
		}

		// Update external display with stream
		externalDisplayManager.updateVideoStream(parsecViewController)
	}
	
	private func configureDisplayResolution() {
		let screenSize: CGSize
		let scaleFactor: CGFloat
		
		if externalDisplayManager.isExternalDisplayConnected {
			screenSize = externalDisplayManager.externalDisplayBounds.size
			scaleFactor = UIScreen.screens.first(where: { $0 != UIScreen.main })?.scale ?? UIScreen.main.scale
			print("Configuring for external display: \(screenSize.width)x\(screenSize.height) @ \(scaleFactor)x")
		} else {
			screenSize = self.parsecViewController.view.frame.size
			scaleFactor = UIScreen.main.nativeScale
			print("Configuring for main display: \(screenSize.width)x\(screenSize.height) @ \(scaleFactor)x")
		}
		
		ParsecResolution.resolutions[1].width = Int(screenSize.width * scaleFactor)
		ParsecResolution.resolutions[1].height = Int(screenSize.height * scaleFactor)
		ParsecResolution.resolutions[1].desc = externalDisplayManager.isExternalDisplayConnected ?
			"External Display Resolution" : "Client Resolution"
	}
	
	func toggleCursorLock() {
		cursorLocked.toggle()
		parsecViewController.setPointerLockPreferred(cursorLocked)
	}

	func disableOverlay()
	{
		hideOverlay = true
		showMenu = false
		// No overlay icon = no zone to escape to; disable zone-dwell detection.
		parsecViewController.setEscapeZone(.zero)
	}
	
	func toggleMute()
	{
		muted.toggle()
		CParsec.setMuted(muted)
	}

	func toggleScrollDirection()
	{
		scrollInverted.toggle()
		SettingsHandler.sessionScrollInverted = scrollInverted
	}

	func changeScrollSensitivity(_ value: Float) {
		scrollSensitivity = value
		SettingsHandler.scrollSensitivity = value
		SettingsHandler.save()
	}
	
	func disconnect()
	{
		// Persist the current overlay/session settings for this host before leaving.
		if let peerID = SettingsHandler.currentHostPeerID {
			SettingsHandler.sessionResolutionX = DataManager.model.resolutionX
			SettingsHandler.sessionResolutionY = DataManager.model.resolutionY
			SettingsHandler.sessionBitrate = DataManager.model.bitrate
			SettingsHandler.sessionConstantFps = DataManager.model.constantFps
			SettingsHandler.sessionMuted = muted
			SettingsHandler.sessionScrollInverted = scrollInverted
			SettingsHandler.saveForHost(peerID)
		}

		CParsec.disconnect()

		// Clear the stream from the external display so it shows the standby screen.
		// GL cleanup happens in ParsecViewController.viewWillDisappear when the view is removed.
		externalDisplayManager.updateVideoStream(nil)

		if let c = controller
		{
			c.setView(.main)
		}
	}
	
	func changeResolution(res: ParsecResolution) {
		DataManager.model.resolutionX = res.width
		DataManager.model.resolutionY = res.height
		CParsec.updateHostVideoConfig()
	}

	func changeBitRate(bitrate: Int) {
		DataManager.model.bitrate = bitrate
		CParsec.updateHostVideoConfig()
	}
	
	func toggleConstantFps() {
		DataManager.model.constantFps.toggle()
		constantFps = DataManager.model.constantFps
		CParsec.updateHostVideoConfig()
	}
	
	func changeDisplay(displayId: String) {
		DataManager.model.output = displayId
		CParsec.updateHostVideoConfig()
	}
	
	func getHostUserData() {
		let data = "".data(using: .utf8)!
		CParsec.sendUserData(type: .getVideoConfig, message: data)
		CParsec.sendUserData(type: .getAdapterInfo, message: data)
	}
}

/// Shown on the internal screen while the video feed is rendered on the external display.
/// Displays live stream metrics and a trackpad usage hint.
private struct ExternalActiveOverlay: View {
	let metricInfo: String

	var body: some View {
		ZStack {
			Color.black

			VStack(spacing: 0) {
				// Status bar at top
				HStack {
					Image(systemName: "tv.fill")
						.font(.system(size: 13))
					Text("External Display Active")
						.font(.system(size: 13, weight: .semibold))
					Spacer()
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 10)
				.background(Color.white.opacity(0.08))

				// Metrics
				Text(metricInfo)
					.font(.system(size: 11, design: .monospaced))
					.foregroundColor(.white.opacity(0.75))
					.multilineTextAlignment(.leading)
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(.horizontal, 16)
					.padding(.vertical, 10)
					.background(Color.white.opacity(0.04))

				Spacer()

				// Trackpad hint
				VStack(spacing: 8) {
					Image(systemName: "hand.point.up.left")
						.font(.system(size: 36))
						.foregroundColor(.white.opacity(0.35))
					Text("Trackpad — swipe to move cursor")
						.font(.caption)
						.foregroundColor(.white.opacity(0.35))
					Text("Two fingers to scroll  ·  Tap to click  ·  Two-finger tap to right-click")
						.font(.caption2)
						.foregroundColor(.white.opacity(0.25))
						.multilineTextAlignment(.center)
				}
				.padding(.bottom, 48)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.foregroundColor(.white)
		.edgesIgnoringSafeArea(.all)
	}
}

private extension View {
	func prefersPersistentSystemOverlaysHidden() -> some View {
		if #available(iOS 16, *) {
			return self.persistentSystemOverlays(.hidden)
		} else {
			return self
		}
	}
}
