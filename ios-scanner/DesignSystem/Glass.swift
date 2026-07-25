import SwiftUI

/// Liquid Glass (iOS 26+) with a graceful `.ultraThinMaterial` fallback for iOS 17–25.
/// Keeps the "glassmorphism" look the product wants while still building on iOS 17.
extension View {
    /// A glass surface with an optional tint. Use for floating panels, overlays and bars.
    @ViewBuilder
    func softGlass(cornerRadius: CGFloat = Radius.card, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                self.glassEffect(.regular.tint(tint.opacity(0.28)), in: .rect(cornerRadius: cornerRadius))
            } else {
                self.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
            }
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(.white.opacity(0.12)))
        }
    }

    /// Interactive glass for tappable floating controls.
    @ViewBuilder
    func interactiveGlass(cornerRadius: CGFloat = Radius.control, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                self.glassEffect(.regular.tint(tint.opacity(0.30)).interactive(),
                                 in: .rect(cornerRadius: cornerRadius))
            } else {
                self.glassEffect(.regular.interactive(), in: .rect(cornerRadius: cornerRadius))
            }
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }
}
