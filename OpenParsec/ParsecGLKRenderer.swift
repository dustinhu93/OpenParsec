#if !os(visionOS)
import GLKit
import ParsecSDK

class ParsecGLKRenderer: NSObject, GLKViewDelegate
{
	var glkView: GLKView
	var lastWidth: CGFloat = 1.0
	let updateImage: () -> Void

	// Tracks whether an external display is currently presenting.
	// Set via ExternalDisplayDidBecomeActive / ExternalDisplayDidBecomeInactive notifications.
	private var isExternalDisplayActive = false

	init(_ view: GLKView, _ updateImage: @escaping () -> Void)
	{
		self.updateImage = updateImage
		glkView = view

		super.init()

		glkView.delegate = self

		NotificationCenter.default.addObserver(
			forName: Notification.Name("ExternalDisplayDidBecomeActive"),
			object: nil,
			queue: .main
		) { [weak self] _ in
			self?.isExternalDisplayActive = true
		}
		NotificationCenter.default.addObserver(
			forName: Notification.Name("ExternalDisplayDidBecomeInactive"),
			object: nil,
			queue: .main
		) { [weak self] _ in
			self?.isExternalDisplayActive = false
		}
	}

	deinit
	{
		NotificationCenter.default.removeObserver(self)
		glkView.delegate = nil
	}

	func glkView(_ view: GLKView, drawIn rect: CGRect)
	{
		let deltaWidth: CGFloat = view.frame.size.width - lastWidth
		if deltaWidth > 0.1 || deltaWidth < -0.1
		{
			CParsec.setFrame(view.frame.size.width, view.frame.size.height, view.contentScaleFactor)
			lastWidth = view.frame.size.width
		}

		guard let window = view.window else { return }
		let isExternalDisplay = window.screen != UIScreen.main

		// External display renderer always renders.
		// Main display renderer only renders when no external display is active.
		if isExternalDisplay || !isExternalDisplayActive {
			CParsec.renderGLFrame(timeout: 16)
			updateImage()
		}

		// Rendering is driven by the CADisplayLink in ParsecGLKViewController for both
		// internal and external displays. No manual setNeedsDisplay() chaining needed.
	}
}
#endif
