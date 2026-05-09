#if !os(visionOS)
import SwiftUI

struct ExternalDisplayView: View {
	var parsecViewController: ParsecViewController?
	
	var body: some View {
		ZStack {
			Color.black.edgesIgnoringSafeArea(.all)
			
			if let parsecViewController = parsecViewController {
				ExternalParsecWrapper(parsecViewController: parsecViewController)
					.edgesIgnoringSafeArea(.all)
			} else {
				VStack {
					Image("IconTransparent")
						.resizable()
						.aspectRatio(contentMode: .fit)
						.frame(width: 100, height: 100)
					
					Text("OpenParsec - External Display")
						.foregroundColor(.white)
						.font(.title)
						.padding()
					
					Text("Waiting for stream...")
						.foregroundColor(.gray)
						.font(.body)
				}
			}
		}
	}
}

// Custom wrapper that creates a new ParsecViewController specifically for external display
struct ExternalParsecWrapper: UIViewControllerRepresentable {
	let parsecViewController: ParsecViewController
	
	func makeUIViewController(context: Context) -> ExternalDisplayViewController {
		let externalVC = ExternalDisplayViewController(mainParsecVC: parsecViewController)
		return externalVC
	}
	
	func updateUIViewController(_ uiViewController: ExternalDisplayViewController, context: Context) {
		// Pass updated ParsecViewController reference so session relaunch works without
		// recreating ExternalDisplayViewController (which would create a second GL context).
		uiViewController.update(mainParsecVC: parsecViewController)
		uiViewController.updateExternalDisplaySize()
	}
}
#endif
