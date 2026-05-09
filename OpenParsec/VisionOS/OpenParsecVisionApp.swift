#if os(visionOS)
import SwiftUI

@main
struct OpenParsecVisionApp: App {
    init() {
        // Disable Metal debug layer BEFORE any Metal device is created.
        // This ensures the SDK gets the concrete device class (not the debug wrapper).
        setenv("MTL_DEBUG_LAYER", "0", 1)
        setenv("MTL_SHADER_VALIDATION", "0", 1)

        CParsec.initialize()
        SettingsHandler.load()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1280, height: 720)
        // .plain removes the automatic glass chrome so the streaming view
        // gets a perfectly rectangular window with no corner clipping.
        // Non-streaming views re-apply glassBackgroundEffect themselves.
        .windowStyle(.plain)
    }
}
#endif
