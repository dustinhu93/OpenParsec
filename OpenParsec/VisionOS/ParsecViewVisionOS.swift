#if os(visionOS)
import SwiftUI
import ParsecSDK
import GameController

struct ParsecViewVisionOS: View {
    var controller: ContentView?

    @State var showDCAlert = false
    @State var DCAlertText = "Disconnected (reason unknown)"
    @State var metricInfo = "Loading..."

    @State var showMenu = false
    @State var muted = false
    @State var constantFps = false
    @State private var isReconnecting = false
    @State private var mouseCaptured = false

    @StateObject private var gamepadController = GamepadControllerVisionOS()

    @State var resolutions: [ParsecResolution]
    @State var bitrates: [Int]
    @State private var reverseScroll = SettingsHandler.reverseScrollWheel

    // Stream resolution — updated from the decoder once the first frame arrives.
    @State private var streamWidth: Int = 0
    @State private var streamHeight: Int = 0

    let timer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    init(_ controller: ContentView?) {
        self.controller = controller
        _resolutions = State(initialValue: ParsecResolution.resolutions)
        _bitrates = State(initialValue: ParsecResolution.bitrates)
    }

    var body: some View {
        ZStack {
            // Metal rendering view (includes UIImageView cursor overlay updated at 90 fps).
            ParsecMetalViewRepresentable()

            // Pointer lock VC embedded as a proper SwiftUI child VC (valid focus environment).
            // Its view is transparent and non-interactive; it only exists for prefersPointerLocked.
            ParsecPointerCaptureRepresentable()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
        }
        // Controls live outside the stream window as a visionOS ornament.
        .ornament(attachmentAnchor: .scene(.bottom)) {
            VStack(spacing: 4) {
                if showMenu {
                    Text(metricInfo)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                }
                HStack(spacing: 8) {
                    // Capture Mouse button — always visible so user can pinch it
                    // to grant pointer lock (visionOS requires a direct interaction).
                    Button(action: toggleMouseCapture) {
                        Label(mouseCaptured ? "Mouse: ON" : "Mouse: OFF",
                              systemImage: mouseCaptured ? "cursorarrow.click.badge.clock" : "cursorarrow")
                            .font(.system(size: 13))
                    }
                    .tint(mouseCaptured ? .green : .secondary)

                    Button(action: {
                        showMenu.toggle()
                        if showMenu { getHostUserData() }
                    }) {
                        Image("IconTransparent")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 28, height: 28)
                    }
                    .help("Toggle controls")

                    if showMenu {
                        Divider().frame(height: 20)

                        Button("Sound: \(muted ? "OFF" : "ON")") { toggleMute() }

                        Menu("Resolution") {
                            ForEach(resolutions, id: \.self) { res in
                                Button(res.desc) { changeResolution(res: res) }
                            }
                        }

                        Menu("Bitrate") {
                            ForEach(bitrates, id: \.self) { bitrate in
                                Button("\(bitrate) Mbps") { changeBitRate(bitrate: bitrate) }
                            }
                        }

                        if DataManager.model.displayConfigs.count > 1 {
                            Menu("Switch Display") {
                                Button("Auto") { changeDisplay(displayId: "none") }
                                ForEach(DataManager.model.displayConfigs, id: \.self) { config in
                                    Button("\(config.name) \(config.adapterName)") {
                                        changeDisplay(displayId: config.id)
                                    }
                                }
                            }
                        }

                        Button("Constant FPS: \(constantFps ? "ON" : "OFF")") { toggleConstantFps() }

                        Button("Scroll: \(reverseScroll ? "Reversed" : "Normal")") { toggleReverseScroll() }

                        Divider().frame(height: 20)

                        Button("Disconnect") { disconnect() }
                            .foregroundColor(.red)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            // Auto-unlock when the user's gaze enters the ornament so the pinch
            // that follows can reach the buttons instead of being eaten by pointer lock.
            .onHover { hovering in
                if hovering && mouseCaptured { toggleMouseCapture() }
            }
            .glassBackgroundEffect()
        }
        // When mouse capture toggles: .none hides resize handles (no corner focus loss),
        // .uniform restores aspect-ratio-locked resizing.
        .onChange(of: mouseCaptured) { _, captured in
            applyResizingRestrictions(captured ? .none : .uniform)
        }
        .onReceive(timer) { _ in poll() }
        .onReceive(NotificationCenter.default.publisher(for: .parsecFocusLost)) { _ in
            if mouseCaptured { toggleMouseCapture() }
        }
        .alert(isPresented: $showDCAlert) {
            Alert(title: Text(DCAlertText), dismissButton: .default(Text("Close"), action: disconnect))
        }
        .onAppear(perform: post)
    }

    // MARK: - Actions

    func post() {
        PointerLock.install()
        constantFps = SettingsHandler.sessionConstantFps
        DataManager.model.constantFps = constantFps
        muted = SettingsHandler.sessionMuted
        CParsec.applyConfig()
        CParsec.setMuted(muted)
        getHostUserData()
        gamepadController.onFirstClickWhenUnlocked = { toggleMouseCapture() }
        gamepadController.setup()
        // Lock window resize to current aspect ratio from the moment streaming starts.
        applyResizingRestrictions(.uniform)
    }

    func toggleMouseCapture() {
        mouseCaptured.toggle()
        PointerLock.isLocked = mouseCaptured
        if mouseCaptured {
            ParsecPointerCaptureVC.current?.activate()
        } else {
            ParsecPointerCaptureVC.current?.deactivate()
        }
    }

    func poll() {
        gamepadController.registerKeyboardHandler()
        if showDCAlert || isReconnecting { return }
        var pcs = ParsecClientStatus()
        let status = CParsec.getStatusEx(&pcs)
        if status != PARSEC_OK {
            if status.rawValue == -14 {
                // DECODE_ERR_DECODE: video decoder crashed but network is alive.
                // Transparently reconnect without leaving the stream view.
                attemptVideoReconnect()
            } else {
                DCAlertText = "Disconnected (code \(status.rawValue))"
                showDCAlert = true
            }
            return
        }
        let str = String.fromBuffer(&pcs.decoder.0.name.0, length: 16)
        metricInfo = "Decode \(String(format: "%.2f", pcs.`self`.metrics.0.decodeLatency))ms  Encode \(String(format: "%.2f", pcs.`self`.metrics.0.encodeLatency))ms  Network \(String(format: "%.2f", pcs.`self`.metrics.0.networkLatency))ms  Bitrate \(String(format: "%.2f", pcs.`self`.metrics.0.bitrate))Mbps  \(pcs.decoder.0.h265 ? "H265" : "H264") \(pcs.decoder.0.width)x\(pcs.decoder.0.height) \(pcs.decoder.0.color444 ? "4:4:4" : "4:2:0") \(str)  Mouse \(CParsec.mousePollingHz)Hz"
        let newW = Int(pcs.decoder.0.width), newH = Int(pcs.decoder.0.height)
        if newW > 0 && newH > 0 && (newW != streamWidth || newH != streamHeight) {
            streamWidth = newW
            streamHeight = newH
            // Snap window to the stream's actual aspect ratio, then re-lock with .uniform.
            if !mouseCaptured { snapAndLockAspectRatio() }
        }
    }

    func attemptVideoReconnect() {
        guard let peerID = SettingsHandler.currentHostPeerID else {
            DCAlertText = "Disconnected (video decoder error)"
            showDCAlert = true
            return
        }
        isReconnecting = true
        metricInfo = "Video decoder error — reconnecting..."
        showMenu = true

        DispatchQueue.global().async {
            CParsec.disconnect()
            let reconnectStatus = CParsec.connect(peerID)
            DispatchQueue.main.async {
                if reconnectStatus != PARSEC_OK {
                    DCAlertText = "Reconnect failed (code \(reconnectStatus.rawValue))"
                    showDCAlert = true
                } else if mouseCaptured {
                    PointerLock.triggerUpdate()
                }
                isReconnecting = false
            }
        }
    }

    func toggleMute() { muted.toggle(); CParsec.setMuted(muted) }

    func disconnect() {
        mouseCaptured = false
        PointerLock.uninstall()
        applyResizingRestrictions(.freeform)  // restore default user-resize behavior
        if let peerID = SettingsHandler.currentHostPeerID {
            SettingsHandler.sessionResolutionX = DataManager.model.resolutionX
            SettingsHandler.sessionResolutionY = DataManager.model.resolutionY
            SettingsHandler.sessionBitrate = DataManager.model.bitrate
            SettingsHandler.sessionConstantFps = DataManager.model.constantFps
            SettingsHandler.sessionMuted = muted
            SettingsHandler.saveForHost(peerID)
        }
        CParsec.disconnect()
        controller?.setView(.main)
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

    func toggleReverseScroll() {
        SettingsHandler.reverseScrollWheel.toggle()
        reverseScroll = SettingsHandler.reverseScrollWheel
        SettingsHandler.save()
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

    // Snaps the window height to match the stream aspect ratio, then locks with .uniform
    // so subsequent user resizes preserve the ratio.
    func snapAndLockAspectRatio() {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first,
              let window = scene.windows.first else { return }
        let w = CGFloat(streamWidth), h = CGFloat(streamHeight)
        let targetHeight = window.bounds.width * h / w
        let prefs = UIWindowScene.GeometryPreferences.Vision(
            size: CGSize(width: window.bounds.width, height: targetHeight),
            minimumSize: nil, maximumSize: nil, resizingRestrictions: .uniform)
        scene.requestGeometryUpdate(prefs)
    }

    func applyResizingRestrictions(_ restrictions: UIWindowScene.ResizingRestrictions) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return }
        let prefs = UIWindowScene.GeometryPreferences.Vision(
            size: nil, minimumSize: nil, maximumSize: nil,
            resizingRestrictions: restrictions)
        scene.requestGeometryUpdate(prefs)
    }

}

#endif
