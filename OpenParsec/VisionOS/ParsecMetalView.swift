#if os(visionOS)
import SwiftUI
import MetalKit
import ParsecSDK
import GameController

extension Notification.Name {
    static let parsecFocusLost = Notification.Name("com.openparsec.focusLost")
}

// MARK: - Metal Renderer

class ParsecMetalRendererVisionOS: NSObject, MTKViewDelegate {
    let metalDevice: MTLDevice
    private var metalCommandQueue: MTLCommandQueue
    private var lastWidth: CGFloat = 0

    // NV12 planes (FORMAT_NV12 — typical VideoToolbox H.264/H.265 output)
    private var yTexture: MTLTexture?    // r8Unorm, luma
    private var uvTexture: MTLTexture?   // rg8Unorm, interleaved CbCr
    // BGRA fallback
    private var bgraTexture: MTLTexture?

    private var currentFormat: ParsecColorFormat = FORMAT_UNKNOWN
    private var frameWidth: Int = 0
    private var frameHeight: Int = 0

    private var nv12Pipeline: MTLRenderPipelineState?
    private var bgraPipeline: MTLRenderPipelineState?

    // Cursor overlay — set by ParsecMetalViewRepresentable after VC is created.
    weak var hostVC: ParsecMetalViewController?
    private var lastCursorImage: CGImage?
    private var lastCursorUIImage: UIImage?

    init(device: MTLDevice) {
        self.metalDevice = device
        self.metalCommandQueue = device.makeCommandQueue()!
        super.init()

        // Patch the SDK's function table so mty_metal_create receives a real device.
        // (Still needed for audio/UI parts of the SDK that use Metal internally.)
        g_parsec_metal_device = Unmanaged.passUnretained(device).toOpaque()
        let fixResult = install_parsec_metal_fix()
        if fixResult != 0 {
            print("[ParsecFix] install_parsec_metal_fix returned \(fixResult)")
        }

        nv12Pipeline = buildNV12Pipeline(device: device)
        bgraPipeline = buildBGRAPipeline(device: device)
    }

    // MARK: - Shader Pipelines

    private func buildNV12Pipeline(device: MTLDevice) -> MTLRenderPipelineState? {
        let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct VertexOut {
            float4 position [[position]];
            float2 texCoord;
        };

        vertex VertexOut vertex_display(uint vid [[vertex_id]]) {
            const float2 pos[] = {float2(-1, 1), float2(-1,-1), float2(1, 1), float2(1,-1)};
            const float2 uv[]  = {float2( 0, 0), float2( 0, 1), float2(1, 0), float2(1, 1)};
            VertexOut out;
            out.position = float4(pos[vid], 0, 1);
            out.texCoord = uv[vid];
            return out;
        }

        // BT.709 limited-range YCbCr → RGB (standard for HD 1080p+ H.264/H.265)
        fragment float4 fragment_nv12(VertexOut in [[stage_in]],
                                      texture2d<float> yTex  [[texture(0)]],
                                      texture2d<float> uvTex [[texture(1)]]) {
            constexpr sampler s(filter::linear);
            float y  = yTex.sample(s, in.texCoord).r  * 255.0 - 16.0;
            float cb = uvTex.sample(s, in.texCoord).r * 255.0 - 128.0;
            float cr = uvTex.sample(s, in.texCoord).g * 255.0 - 128.0;

            float r = (1.164 * y              + 1.793 * cr) / 255.0;
            float g = (1.164 * y - 0.213 * cb - 0.533 * cr) / 255.0;
            float b = (1.164 * y + 2.112 * cb             ) / 255.0;
            return float4(clamp(r,0.,1.), clamp(g,0.,1.), clamp(b,0.,1.), 1.0);
        }
        """
        guard let lib = try? device.makeLibrary(source: source, options: nil),
              let vert = lib.makeFunction(name: "vertex_display"),
              let frag = lib.makeFunction(name: "fragment_nv12") else {
            print("[ParsecDisplay] Failed to compile NV12 shaders")
            return nil
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vert
        desc.fragmentFunction = frag
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? device.makeRenderPipelineState(descriptor: desc)
    }

    private func buildBGRAPipeline(device: MTLDevice) -> MTLRenderPipelineState? {
        let source = """
        #include <metal_stdlib>
        using namespace metal;

        struct VertexOut {
            float4 position [[position]];
            float2 texCoord;
        };

        vertex VertexOut vertex_display(uint vid [[vertex_id]]) {
            const float2 pos[] = {float2(-1, 1), float2(-1,-1), float2(1, 1), float2(1,-1)};
            const float2 uv[]  = {float2( 0, 0), float2( 0, 1), float2(1, 0), float2(1, 1)};
            VertexOut out;
            out.position = float4(pos[vid], 0, 1);
            out.texCoord = uv[vid];
            return out;
        }

        fragment float4 fragment_bgra(VertexOut in [[stage_in]],
                                      texture2d<float> tex [[texture(0)]]) {
            constexpr sampler s(filter::linear);
            return tex.sample(s, in.texCoord);
        }
        """
        guard let lib = try? device.makeLibrary(source: source, options: nil),
              let vert = lib.makeFunction(name: "vertex_display"),
              let frag = lib.makeFunction(name: "fragment_bgra") else {
            print("[ParsecDisplay] Failed to compile BGRA shaders")
            return nil
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vert
        desc.fragmentFunction = frag
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? device.makeRenderPipelineState(descriptor: desc)
    }

    // MARK: - Frame Upload

    // Called from within ParsecClientPollFrame callback (CPU side, render thread).
    // Image pointer is only valid for the duration of this call.
    private func uploadFrame(frame: ParsecFrame, image: UnsafeRawPointer) {
        let w = Int(frame.fullWidth)
        let h = Int(frame.fullHeight)

        if currentFormat != frame.format || frameWidth != w || frameHeight != h {
            currentFormat = frame.format
            frameWidth = w
            frameHeight = h
            rebuildTextures(w: w, h: h, format: frame.format)
            print("[ParsecDisplay] Frame format=\(frame.format.rawValue) \(w)x\(h) visible=\(frame.width)x\(frame.height)")
        }

        switch frame.format {
        case FORMAT_NV12:
            yTexture?.replace(region: MTLRegionMake2D(0, 0, w, h),
                              mipmapLevel: 0, withBytes: image, bytesPerRow: w)
            let uvOffset = w * h
            let uvPtr = image + uvOffset
            uvTexture?.replace(region: MTLRegionMake2D(0, 0, w / 2, h / 2),
                               mipmapLevel: 0, withBytes: uvPtr, bytesPerRow: w)
        case FORMAT_BGRA:
            bgraTexture?.replace(region: MTLRegionMake2D(0, 0, w, h),
                                 mipmapLevel: 0, withBytes: image, bytesPerRow: w * 4)
        default:
            break
        }
    }

    private func rebuildTextures(w: Int, h: Int, format: ParsecColorFormat) {
        func sharedTex(_ fmt: MTLPixelFormat, _ tw: Int, _ th: Int) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: tw, height: th, mipmapped: false)
            d.storageMode = .shared
            d.usage = .shaderRead
            return metalDevice.makeTexture(descriptor: d)
        }
        switch format {
        case FORMAT_NV12:
            yTexture   = sharedTex(.r8Unorm,   w,     h)
            uvTexture  = sharedTex(.rg8Unorm,  w / 2, h / 2)
            bgraTexture = nil
        case FORMAT_BGRA:
            bgraTexture = sharedTex(.bgra8Unorm, w, h)
            yTexture = nil; uvTexture = nil
        default:
            break
        }
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        let scale = view.contentScaleFactor
        CParsec.setFrame(size.width / scale, size.height / scale, scale)
        lastWidth = size.width
    }

    func draw(in view: MTKView) {
        let drawableSize = view.drawableSize
        if abs(drawableSize.width - lastWidth) > 0.1 {
            let scale = view.contentScaleFactor
            CParsec.setFrame(drawableSize.width / scale, drawableSize.height / scale, scale)
            lastWidth = drawableSize.width
        }

        // Poll for the next decoded video frame. The callback uploads pixel data to
        // our .shared textures synchronously before pollVideoFrame returns.
        CParsec.pollVideoFrame(timeout: 0) { [weak self] frame, image in
            self?.uploadFrame(frame: frame, image: image)
        }

        guard let drawable = view.currentDrawable,
              let renderPassDesc = view.currentRenderPassDescriptor,
              let commandBuffer = metalCommandQueue.makeCommandBuffer() else { return }

        let didEncode: Bool
        if currentFormat == FORMAT_NV12,
           let yTex = yTexture, let uvTex = uvTexture,
           let pipeline = nv12Pipeline,
           let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDesc) {
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(yTex,  index: 0)
            encoder.setFragmentTexture(uvTex, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()
            didEncode = true
        } else if currentFormat == FORMAT_BGRA,
                  let tex = bgraTexture,
                  let pipeline = bgraPipeline,
                  let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDesc) {
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(tex, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()
            didEncode = true
        } else {
            didEncode = false
        }

        if didEncode {
            commandBuffer.present(drawable)
        }
        commandBuffer.commit()

        updateCursorOverlay()

        // Re-assert pointer lock every frame. draw(in:) runs on the main thread.
        if PointerLock.isLocked, let captureVC = ParsecPointerCaptureVC.current {
            if !captureVC.isFirstResponder { captureVC.becomeFirstResponder() }
            captureVC.setNeedsUpdateOfPrefersPointerLocked()
        }
    }

    // Updates the UIImageView cursor overlay directly on the main thread (draw runs on main).
    // This avoids SwiftUI @State batching lag that caused the cursor to trail the stream by 1-2 frames.
    private func updateCursorOverlay() {
        guard let hostVC = hostVC else { return }
        let info = CParsec.mouseInfo
        let cursorView = hostVC.cursorView
        if info.cursorHidden {
            if !cursorView.isHidden { cursorView.isHidden = true }
            return
        }
        if let cgImg = info.cursorImg, cgImg !== lastCursorImage {
            lastCursorImage = cgImg
            lastCursorUIImage = UIImage(cgImage: cgImg)
            cursorView.image = lastCursorUIImage
        }
        let scale = CGFloat(SettingsHandler.cursorScale)
        let w = CGFloat(info.cursorWidth) * scale
        let h = CGFloat(info.cursorHeight) * scale
        let (ix, iy) = CParsec.interpolatedMousePosition(at: CACurrentMediaTime())
        let x = ix - CGFloat(info.cursorHotX) * scale
        let y = iy - CGFloat(info.cursorHotY) * scale
        cursorView.frame = CGRect(x: x, y: y, width: w, height: h)
        if cursorView.isHidden { cursorView.isHidden = false }
    }
}

// Swizzles UIViewController.prefersPointerLocked on every instance so that the
// system pointer dot disappears regardless of which VC SwiftUI places at the top
// of the hierarchy.  Only active while PointerLock.isLocked == true.
//
// Also re-requests the lock whenever visionOS drops it (UIPointerLockState change),
// when a mouse connects, or when the app returns to the foreground — matching the
// technique used by Moonlight for visionOS.
enum PointerLock {
    // Desired state: we want the pointer locked.
    static var isLocked: Bool = false {
        didSet {
            guard oldValue != isLocked else { return }
            if !isLocked { actuallyLocked = false }
            DispatchQueue.main.async { triggerUpdate() }
        }
    }

    // Actual state: visionOS has confirmed the lock is held.
    // Gate all mouse-delta forwarding on this flag so that when the dot is
    // visible (lock not granted / ornament focused) mouse doesn't move the host cursor.
    static var actuallyLocked: Bool = false

    private static let _swizzleOnce: Void = {
        let orig = #selector(getter: UIViewController.prefersPointerLocked)
        let swiz = #selector(getter: UIViewController._parsec_prefersPointerLocked)
        guard let m1 = class_getInstanceMethod(UIViewController.self, orig),
              let m2 = class_getInstanceMethod(UIViewController.self, swiz) else { return }
        method_exchangeImplementations(m1, m2)
    }()

    static func install() {
        _ = _swizzleOnce
        NotificationCenter.default.addObserver(_observer,
            selector: #selector(PointerLockObserver.pointerLockStateChanged(_:)),
            name: UIPointerLockState.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(_observer,
            selector: #selector(PointerLockObserver.mouseChanged),
            name: .GCMouseDidConnect, object: nil)
        NotificationCenter.default.addObserver(_observer,
            selector: #selector(PointerLockObserver.mouseChanged),
            name: .GCMouseDidDisconnect, object: nil)
        NotificationCenter.default.addObserver(_observer,
            selector: #selector(PointerLockObserver.didEnterBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(_observer,
            selector: #selector(PointerLockObserver.willEnterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil)
        // Unlock when another window (e.g. Mac Virtual Display) becomes key.
        NotificationCenter.default.addObserver(_observer,
            selector: #selector(PointerLockObserver.windowResignedKey(_:)),
            name: UIWindow.didResignKeyNotification, object: nil)
    }

    static func uninstall() {
        isLocked = false
        NotificationCenter.default.removeObserver(_observer)
    }

    static func triggerUpdate() {
        // Notify the topmost presented VC directly — it is the one visionOS queries.
        ParsecPointerCaptureVC.current?.setNeedsUpdateOfPrefersPointerLocked()
        // Also notify root VCs in case the system queries from the window root.
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for window in ws.windows {
                window.rootViewController?.setNeedsUpdateOfPrefersPointerLocked()
            }
        }
    }

    private static let _observer = PointerLockObserver()
}

// Helper that receives notifications on behalf of the PointerLock enum.
class PointerLockObserver: NSObject {
    // Pending work item for a "lock dropped" transition.
    // Cancelled if the lock comes back within the debounce window.
    private var lockDropWork: DispatchWorkItem?

    @objc func pointerLockStateChanged(_ note: Notification) {
        guard let scene = note.userInfo?[UIPointerLockState.sceneUserInfoKey] as? UIWindowScene else { return }
        let nowLocked = scene.pointerLockState?.isLocked ?? false

        if nowLocked {
            lockDropWork?.cancel()
            lockDropWork = nil
            PointerLock.actuallyLocked = true
        } else if PointerLock.isLocked {
            PointerLock.actuallyLocked = false
            lockDropWork?.cancel()
            // One immediate re-assert handles transient drops during fast mouse movement.
            PointerLock.triggerUpdate()
            // If the lock stays dropped for 300ms, the user deliberately looked away — unlock.
            let item = DispatchWorkItem { [weak self] in
                self?.lockDropWork = nil
                guard PointerLock.isLocked else { return }
                NotificationCenter.default.post(name: .parsecFocusLost, object: nil)
            }
            lockDropWork = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
        }
    }

    @objc func mouseChanged() {
        guard UIApplication.shared.applicationState == .active else { return }
        PointerLock.triggerUpdate()
        // Connecting a BT mouse can disrupt Mac Virtual Display keyboard routing.
        // Re-announce the UIKeyInput session after a short settle delay.
        guard PointerLock.isLocked else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            guard PointerLock.isLocked else { return }
            ParsecPointerCaptureVC.current?.activate()
        }
    }

    @objc func windowResignedKey(_ note: Notification) {
        // Only act when we're locked and our app's window lost key status.
        guard PointerLock.isLocked,
              let window = note.object as? UIWindow,
              window.windowScene != nil else { return }
        NotificationCenter.default.post(name: .parsecFocusLost, object: nil)
    }

    @objc func didEnterBackground() {
        lockDropWork?.cancel(); lockDropWork = nil
        if PointerLock.isLocked { PointerLock.actuallyLocked = false }
    }

    @objc func willEnterForeground() {
        if PointerLock.isLocked { PointerLock.triggerUpdate() }
    }
}

extension UIViewController {
    @objc dynamic var _parsec_prefersPointerLocked: Bool {
        if PointerLock.isLocked { return true }
        return self._parsec_prefersPointerLocked  // calls original after swap
    }
}

// View controller whose view IS a container with the MTKView and a software cursor overlay.
class ParsecMetalViewController: UIViewController, UIPointerInteractionDelegate {
    let metalView = MTKView()
    // Software cursor: updated directly from draw(in:) at 90 fps, bypassing SwiftUI batching.
    let cursorView: UIImageView = {
        let iv = UIImageView()
        iv.isHidden = true
        iv.isUserInteractionEnabled = false
        iv.contentMode = .scaleToFill
        return iv
    }()

    override var prefersPointerLocked: Bool { PointerLock.isLocked }

    override func loadView() {
        let container = UIView()
        container.backgroundColor = .black
        metalView.frame = container.bounds
        metalView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(metalView)
        container.addSubview(cursorView)
        view = container
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // visionOS may not propagate display scale to MTKView automatically when embedded
        // via UIViewControllerRepresentable. Set it before the drawable size is first
        // determined so Parsec streams at the full native resolution instead of 1×.
        let scale = traitCollection.displayScale
        if metalView.contentScaleFactor != scale {
            metalView.contentScaleFactor = scale
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        view.addInteraction(UIPointerInteraction(delegate: self))
    }

    func pointerInteraction(_ interaction: UIPointerInteraction,
                            regionFor request: UIPointerRegionRequest,
                            defaultRegion: UIPointerRegion) -> UIPointerRegion? {
        guard PointerLock.isLocked else { return nil }
        return defaultRegion
    }

    func pointerInteraction(_ interaction: UIPointerInteraction,
                            styleFor region: UIPointerRegion) -> UIPointerStyle? {
        return .hidden()
    }
}

// Transparent fullscreen VC embedded via UIViewControllerRepresentable in the ZStack,
// making it a proper child VC in the SwiftUI/UIKit hierarchy (valid focus environment).
// visionOS evaluates prefersPointerLocked starting from the first responder up the chain.
//
// UIKeyInput conformance is intentional: advertising a text input session causes
// visionOS to claim the keyboard from Mac Virtual Display and route events here via
// pressesBegan/pressesEnded (HID keycodes).  insertText/deleteBackward are no-ops
// since we forward via keyCode, not characters.  An empty inputView suppresses the
// system keyboard overlay.
class ParsecPointerCaptureVC: UIViewController, UIKeyInput {
    static weak var current: ParsecPointerCaptureVC?

    override var canBecomeFirstResponder: Bool { true }

    // UIKeyInput — advertises a text input session so visionOS routes Mac Virtual
    // Display keyboard events to us instead of the Mac.
    var hasText: Bool { false }
    func insertText(_ text: String) {}
    func deleteBackward() {}
    // Suppress the system keyboard suggestion overlay.
    override var inputView: UIView? { UIView(frame: .zero) }

    override var prefersPointerLocked: Bool { PointerLock.isLocked }

    override func loadView() {
        let v = UIView()
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        view = v
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Self.current = self
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if Self.current === self { Self.current = nil }
    }

    func activate() {
        let wasFirstResponder = isFirstResponder
        becomeFirstResponder()
        // Only announce the UIKeyInput session when newly becoming first responder.
        // Calling reloadInputViews() while already first responder tears down and
        // re-establishes the RTI screencontinuity session on every call, flooding
        // the log with "com.apple.rti-screencontinuity invalidated" errors.
        if !wasFirstResponder {
            reloadInputViews()
        }
        setNeedsUpdateOfPrefersPointerLocked()
    }

    func deactivate() {
        resignFirstResponder()
        // endEditing(true) forcefully ends the UIKeyInput session so visionOS releases
        // keyboard routing back to Mac Virtual Display (resignFirstResponder alone doesn't
        // reliably terminate the session from the system's perspective).
        view.window?.endEditing(true)
        setNeedsUpdateOfPrefersPointerLocked()
    }

    // UIPress path for keyboards arriving via Mac Virtual Display (or any keyboard
    // not captured by GCKeyboard).  Always forward — GCKeyboard and UIPress are on
    // separate delivery paths and in practice don't both fire for the same physical
    // keyboard (Mac Virtual Display keyboard is invisible to GCKeyboard, and a
    // keyboard paired directly to Vision Pro delivers via GCKeyboard only).
    private func forwardPress(_ press: UIPress, isOn: Bool) {
        guard let key = press.key else { return }
        // GCKeyboard.coalesced captures all keyboards once UIKeyInput is active (including
        // the Mac Virtual Display keyboard). Skip UIPress forwarding to avoid double-sends.
        guard GCKeyboard.coalesced == nil else { return }
        CParsec.sendRawKeycode(UInt32(key.keyCode.rawValue), isOn: isOn)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        presses.forEach { forwardPress($0, isOn: true) }
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        presses.forEach { forwardPress($0, isOn: false) }
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        presses.forEach { forwardPress($0, isOn: false) }
        super.pressesCancelled(presses, with: event)
    }
}

// Embed ParsecPointerCaptureVC as a proper SwiftUI child VC (not as a UIHostingController
// subview, which Apple explicitly says is unsupported and breaks the focus system).
struct ParsecPointerCaptureRepresentable: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> ParsecPointerCaptureVC { ParsecPointerCaptureVC() }
    func updateUIViewController(_ uiViewController: ParsecPointerCaptureVC, context: Context) {}
}

struct ParsecMetalViewRepresentable: UIViewControllerRepresentable {
    func makeCoordinator() -> ParsecMetalRendererVisionOS {
        let device = MTLCreateSystemDefaultDevice()!
        return ParsecMetalRendererVisionOS(device: device)
    }

    func makeUIViewController(context: Context) -> ParsecMetalViewController {
        let vc = ParsecMetalViewController()
        context.coordinator.hostVC = vc
        let metalView = vc.metalView
        metalView.device = context.coordinator.metalDevice
        metalView.delegate = context.coordinator
        metalView.preferredFramesPerSecond = 90
        metalView.framebufferOnly = false
        metalView.colorPixelFormat = .bgra8Unorm
        metalView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        metalView.enableSetNeedsDisplay = false
        metalView.isPaused = false
        return vc
    }

    func updateUIViewController(_ uiViewController: ParsecMetalViewController, context: Context) {}
}

#endif
