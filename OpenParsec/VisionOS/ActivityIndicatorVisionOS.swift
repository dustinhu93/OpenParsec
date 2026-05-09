#if os(visionOS)
import SwiftUI

struct ActivityIndicator: View {
    @Binding var isAnimating: Bool
    // Ignored on visionOS, kept for API compatibility
    var style: Int = 0
    var tint: Color = .white

    init(isAnimating: Binding<Bool>, style: Any, tint: Any) {
        self._isAnimating = isAnimating
    }

    var body: some View {
        if isAnimating {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(.white)
        }
    }
}
#endif
