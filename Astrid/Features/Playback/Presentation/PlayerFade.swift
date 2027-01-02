import SwiftUI

/// Fades a layer over the picture in and out. A `.transition` plays only when an
/// animation around it follows the value that adds the view, so this owns both.
struct PlayerFade<Content: View>: View {
    let isShown: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            if isShown { content().transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.12), value: isShown)
    }
}
