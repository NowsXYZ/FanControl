import SwiftUI

// Small shared pieces of the dashboard UI.

extension View {
    /// The rounded panel every section sits in.
    func card(border: Color = Color(nsColor: .separatorColor), lineWidth: CGFloat = 1) -> some View {
        background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(border, lineWidth: lineWidth))
    }
}

struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

extension Binding where Value == Double {
    /// Snap to a step without the tick marks a stepped Slider draws.
    func rounded(to step: Double) -> Binding<Double> {
        Binding(get: { wrappedValue }, set: { wrappedValue = ($0 / step).rounded() * step })
    }
}
