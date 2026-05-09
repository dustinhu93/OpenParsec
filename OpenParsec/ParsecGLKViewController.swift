#if !os(visionOS)
//import SwiftUI
//import GLKit
//
//struct ParsecGLKViewController:UIViewControllerRepresentable
//{
//	let glkView = GLKView()
//	let glkViewController = GLKViewController()
//	let onBeforeRender:() -> Void
//
//	func makeCoordinator() -> ParsecGLKRenderer
//	{
//		ParsecGLKRenderer(glkView, glkViewController, onBeforeRender)
//	}
//
//	func makeUIViewController(context:UIViewControllerRepresentableContext<ParsecGLKViewController>) -> GLKViewController
//	{
//		glkView.context = EAGLContext(api:.openGLES3)!
//		glkViewController.view = glkView
//		glkViewController.preferredFramesPerSecond = 60
//		return glkViewController
//	}
//
//	func updateUIViewController(_ uiViewController:GLKViewController, context:UIViewControllerRepresentableContext<ParsecGLKViewController>) { }
//}

import UIKit
import GLKit

class ParsecGLKViewController : ParsecPlayground {

	var glkView: GLKView!
	var glkRenderer: ParsecGLKRenderer!
	let updateImage: () -> Void
	private var displayLink: CADisplayLink?

	let viewController: UIViewController

	// Single shared EAGLContext reused by every ParsecGLKViewController instance.
	// ParsecClientGLRenderFrame initialises its GL resources (textures, shaders, VBOs)
	// in the first context it is called with. Subsequent calls from a *different* context
	// cannot see those resources — the video frame never appears. Sharing one context
	// across both the internal and external GLKViews avoids this problem entirely.
	static let sharedGLContext: EAGLContext = EAGLContext(api: .openGLES3)!

	required init(viewController: UIViewController, updateImage: @escaping () -> Void) {
		self.viewController = viewController
		self.updateImage = updateImage
	}

	public func viewDidLoad() {
		glkView = GLKView(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: UIScreen.main.bounds.height))
		glkView.context = ParsecGLKViewController.sharedGLContext
		glkView.enableSetNeedsDisplay = false
		// Disable user interaction on the GLKView so that hover and touch events
		// pass through to the parent view controller's gesture recognizers.
		glkView.isUserInteractionEnabled = false
		glkRenderer = ParsecGLKRenderer(glkView, updateImage)
		self.viewController.view.addSubview(glkView)

		// CADisplayLink drives the render loop at 60fps for both internal and external displays.
		// This replaces GLKViewController and works regardless of VC hierarchy depth.
		displayLink = CADisplayLink(target: self, selector: #selector(renderFrame))
		displayLink?.preferredFramesPerSecond = 60
		displayLink?.add(to: .main, forMode: .common)
	}

	public func viewDidAppear() {
		// Display link is already running from viewDidLoad.
	}

	@objc private func renderFrame() {
		glkView?.display()
	}

	func cleanUp() {
		guard glkView != nil else { return }
		displayLink?.invalidate()
		displayLink = nil
		glkView.removeFromSuperview()
		glkView.delegate = nil
		glkRenderer = nil
		glkView = nil
		// Do NOT nil the shared context — other GLKViews may still be using it.
	}

	func updateSize(width: CGFloat, height: CGFloat) {
		// Set the full frame (not just size) and force layout so the CAEAGLLayer
		// backing store resizes immediately. Without layoutIfNeeded() the drawable
		// dimensions lag behind and the video appears cropped/small on replug.
		glkView.frame = CGRect(x: 0, y: 0, width: width, height: height)
		glkView.layoutIfNeeded()
		// Reset lastWidth so the renderer unconditionally calls CParsec.setFrame
		// on the next draw, picking up the new dimensions.
		glkRenderer?.lastWidth = 0
	}


}
#endif
