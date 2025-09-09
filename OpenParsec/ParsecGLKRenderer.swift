import GLKit
import ParsecSDK

class ParsecGLKRenderer:NSObject, GLKViewDelegate, GLKViewControllerDelegate
{
	var glkView:GLKView
	var glkViewController:GLKViewController
	
	var lastWidth:CGFloat = 1.0

	var lastImg: CGImage?
	let updateImage: () -> Void
	private var isExternalDisplayActive = false
	
	init(_ view:GLKView, _ viewController:GLKViewController,_ updateImage: @escaping () -> Void)
	{
		self.updateImage = updateImage
		glkView = view
		glkViewController = viewController

		super.init()

		glkView.delegate = self
		glkViewController.delegate = self
		
		// Listen for external display state changes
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
		glkView.delegate = nil
		glkViewController.delegate = nil
		NotificationCenter.default.removeObserver(self)
	}

	func glkView(_ view:GLKView, drawIn rect:CGRect)
	{
		let deltaWidth: CGFloat = view.frame.size.width - lastWidth
		if deltaWidth > 0.1 || deltaWidth < -0.1
		{
			CParsec.setFrame(view.frame.size.width, view.frame.size.height, view.contentScaleFactor)
			lastWidth = view.frame.size.width
		}
		
		// Only render if this is the correct display
		let shouldRender = checkIfShouldRender(view: view)
		
		if shouldRender {
			CParsec.renderGLFrame(timeout:16)
			updateImage()
		}
	}
	
	private func checkIfShouldRender(view: GLKView) -> Bool {
		// Check if this view belongs to an external display
		guard let window = view.window else { return false }
		let isExternalDisplay = window.screen != UIScreen.main
		
		// External display always renders when it exists
		if isExternalDisplay {
			return true
		}
		
		// Main display only renders when no external display is active
		return !isExternalDisplayActive
	}

	func glkViewControllerUpdate(_ controller:GLKViewController) { }
}
