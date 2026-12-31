import SwiftUI

/// Motion on the dashboard pages. All of it answers something the person did, runs once
/// and stops. Live readings never animate: with one arriving every two
/// seconds the window would hardly stop rendering, and rolling the numbers
/// alone took the page from 2% to 17% of a core.
enum Motion {
    /// Choosing something else to look at.
    static let select = Animation.easeInOut(duration: 0.25)
    /// A chart or bar drawing itself in.
    static let draw = Animation.easeOut(duration: 0.5)
    static let hover = Animation.easeOut(duration: 0.15)
}

extension AnyTransition {
    /// One set of readings giving way to another. The old leaves before
    /// the new arrives, so two sets of numbers never show through each other.
    static var contentSwap: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.07)),
                    removal: .opacity.animation(.easeOut(duration: 0.08)))
    }
}

extension View {
    /// Uncovers the view from `edge`, once, when it first appears.
    func drawsIn(from edge: Edge) -> some View { modifier(DrawIn(edge: edge)) }
}

/// Moves a clip rather than the content, so a chart is drawn once and not
/// again for every frame.
private struct DrawIn: ViewModifier {
    let edge: Edge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDrawn = false

    func body(content: Content) -> some View {
        content
            .clipShape(Uncovered(edge: edge, fraction: isDrawn || reduceMotion ? 1 : 0))
            .onAppear { withAnimation(Motion.draw) { isDrawn = true } }
    }
}

private nonisolated struct Uncovered: Shape {
    let edge: Edge
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let width = rect.width * fraction, height = rect.height * fraction
        let uncovered = switch edge {
        case .leading: CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)
        case .trailing: CGRect(x: rect.maxX - width, y: rect.minY, width: width, height: rect.height)
        case .top: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: height)
        case .bottom: CGRect(x: rect.minX, y: rect.maxY - height, width: rect.width, height: height)
        }
        return Path(uncovered)
    }
}
