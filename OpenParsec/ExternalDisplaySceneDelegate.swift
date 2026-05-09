#if !os(visionOS)
import UIKit
import SwiftUI

class ExternalDisplaySceneDelegate: UIResponder, UIWindowSceneDelegate {
    
    var window: UIWindow?
    
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        
        // Only handle real external display sessions, not regular app windows.
        if #available(iOS 16, *) {
            guard session.role == .windowExternalDisplayNonInteractive else { return }
        } else {
            guard windowScene.screen != UIScreen.main else { return }
        }
        
        // Create external display content
        let externalView = ExternalDisplayView()
        let hostingController = UIHostingController(rootView: externalView)
        
        window = UIWindow(windowScene: windowScene)
        window?.rootViewController = hostingController
        window?.makeKeyAndVisible()
        
        // Notify the main app that external display is connected
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: Notification.Name("ExternalDisplayConnected"),
                object: windowScene
            )
        }
    }
    
    func sceneDidDisconnect(_ scene: UIScene) {
        // Notify the main app that external display is disconnected
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: Notification.Name("ExternalDisplayDisconnected"),
                object: scene
            )
        }
    }
}
#endif
