import AppKit
import SwiftUI

struct GlassAnnulus: Shape {
    let innerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        path.move(to: CGPoint(x: center.x + radius, y: center.y))
        path.addArc(center: center, radius: radius, startAngle: .zero, endAngle: .degrees(180), clockwise: false)
        path.addArc(center: center, radius: radius, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
        path.closeSubpath()

        // Opposite winding leaves the center open under nonzero fill.
        path.move(to: CGPoint(x: center.x + innerRadius, y: center.y))
        path.addArc(center: center, radius: innerRadius, startAngle: .zero, endAngle: .degrees(-180), clockwise: true)
        path.addArc(center: center, radius: innerRadius, startAngle: .degrees(-180), endAngle: .degrees(-360), clockwise: true)
        path.closeSubpath()
        return path
    }
}

private struct WheelGlass: View {
    let innerRadius: CGFloat

    var body: some View {
        Color.clear.glassEffect(.clear, in: GlassAnnulus(innerRadius: innerRadius))
    }
}

@objc(MagicTouchGlassAnnulusView)
public final class GlassAnnulusHost: NSView {
    private let glass = NSHostingView(rootView: WheelGlass(innerRadius: 70.4))

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("Storyboard initialization is unsupported") }

    @objc public var innerRadius: CGFloat = 70.4 {
        didSet {
            if oldValue != innerRadius {
                glass.rootView = WheelGlass(innerRadius: innerRadius)
            }
        }
    }
}
