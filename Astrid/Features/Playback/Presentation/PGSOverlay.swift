import SwiftUI

/// Positions are in the authored video plane, including any black bars
/// encoded into the picture. Match the player's aspect-fit rectangle.
struct PGSOverlay: View {
    let frame: PGSTimeline.Frame
    let aspect: CGFloat
    let bottomInset: CGFloat

    var body: some View {
        GeometryReader { geometry in
            let bounds = geometry.size
            let ratio = aspect > 0 ? aspect : frame.size.width / frame.size.height
            let width = min(bounds.width, bounds.height * ratio)
            let height = width / ratio
            let sx = width / frame.size.width
            let sy = height / frame.size.height
            let top = (bounds.height - height) / 2
            let bottom = frame.layers.map { $0.frame.maxY }.max() ?? 0
            let lift = max(0, top + bottom * sy + bottomInset - bounds.height)
            ForEach(frame.layers.indices, id: \.self) { index in
                let layer = frame.layers[index]
                let rect = layer.frame
                Image(decorative: layer.image, scale: 1)
                    .resizable()
                    .frame(width: rect.width * sx, height: rect.height * sy)
                    .position(x: (bounds.width - width) / 2 + rect.midX * sx,
                              y: top + rect.midY * sy - (rect.midY > frame.size.height / 2 ? lift : 0))
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
