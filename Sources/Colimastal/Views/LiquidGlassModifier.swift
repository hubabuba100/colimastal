import SwiftUI

extension View {
    /// Applies native Liquid Glass on macOS 26+ with an ultra-thin material fallback on older macOS releases.
    @ViewBuilder
    func liquidGlass<S: Shape>(in shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }

    /// Applies interactive Liquid Glass on macOS 26+ with an ultra-thin material fallback on older macOS releases.
    @ViewBuilder
    func interactiveLiquidGlass<S: Shape>(in shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }
}
