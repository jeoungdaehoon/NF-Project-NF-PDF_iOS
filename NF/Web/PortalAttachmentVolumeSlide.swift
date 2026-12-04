import SwiftUI

/// Native counterpart of the portal's linked-document-panel-in/out keyframes.
struct PortalAttachmentVolumeSlide: ViewModifier {
    let width: CGFloat
    let isClosing: Bool
    let onClosed: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = 0.0

    func body(content: Content) -> some View {
        content
            .modifier(PortalAttachmentSlideTransform(width: width, progress: reduceMotion ? 1 : progress))
            .allowsHitTesting(!isClosing)
            .accessibilityHidden(isClosing)
            .onAppear {
                withAnimation(reduceMotion ? nil : .linear(duration: 0.52)) {
                    progress = 1
                }
            }
            .onChange(of: isClosing) { _, closing in
                guard closing else { return }
                withAnimation(reduceMotion ? nil : .linear(duration: 0.52), completionCriteria: .removed) {
                    progress = 2
                } completion: {
                    onClosed()
                }
            }
    }
}

private nonisolated struct PortalAttachmentSlideTransform: ViewModifier, Animatable {
    let width: CGFloat
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private struct Frame {
        var time: Double
        var offset: CGFloat
        var scale: CGFloat
        var opacity: Double
    }

    private static let entrance = [
        Frame(time: 0, offset: 1.04, scale: 0.97, opacity: 0),
        Frame(time: 0.62, offset: -0.018, scale: 1.006, opacity: 1),
        Frame(time: 0.82, offset: 0.007, scale: 0.998, opacity: 1),
        Frame(time: 1, offset: 0, scale: 1, opacity: 1),
    ]
    private static let exit = [
        Frame(time: 0, offset: 0, scale: 1, opacity: 1),
        Frame(time: 0.38, offset: -0.018, scale: 1.006, opacity: 1),
        Frame(time: 0.58, offset: 0.007, scale: 0.998, opacity: 1),
        Frame(time: 1, offset: 1.04, scale: 0.97, opacity: 1),
    ]
    private static let easing = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.22, y: 1),
        endControlPoint: UnitPoint(x: 0.36, y: 1)
    )

    func body(content: Content) -> some View {
        let frames = progress <= 1 ? Self.entrance : Self.exit
        let time = min(1, max(0, progress <= 1 ? progress : progress - 1))
        let index = frames.indices.dropFirst().first { time <= frames[$0].time } ?? frames.count - 1
        let start = frames[index - 1]
        let end = frames[index]
        let amount = Self.easing.value(at: (time - start.time) / (end.time - start.time))

        content
            .scaleEffect(x: start.scale + (end.scale - start.scale) * amount, y: 1, anchor: .trailing)
            .offset(x: width * (start.offset + (end.offset - start.offset) * amount))
            .opacity(start.opacity + (end.opacity - start.opacity) * amount)
    }
}
