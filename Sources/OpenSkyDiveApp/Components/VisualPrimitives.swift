import SwiftUI

// MARK: - OpenAI Skydive Vector Overlay Shapes & Kinesthetics

/// Organic hand-drawn-feel 385-degree vector ellipse for `overlay_circle_highlight`.
public struct HandDrawnCircleShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let rx = rect.width / 2
        let ry = rect.height / 2
        let steps = 72
        var path = Path()

        for i in 0...steps {
            let frac = Double(i) / Double(steps)
            let theta = -Double.pi * 0.62 + frac * (Double.pi * 2.14)
            let organic = 1.0 + 0.032 * sin(theta * 2.0 + 0.7) + 0.018 * cos(theta * 3.0)
            let x = cx + cos(theta) * rx * organic
            let y = cy + sin(theta) * ry * (organic * (1.0 - 0.025 * frac))
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}

/// Clean vector pointer arrow matching `v1_ps_05.png` (supports both gentle curved leader lines and crisp straight arrows).
public struct SkydivePointerArrowShape: Shape {
    public let from: CGPoint
    public let to: CGPoint
    public let curved: Bool

    public init(from: CGPoint, to: CGPoint, curved: Bool = true) {
        self.from = from
        self.to = to
        self.curved = curved
    }

    public func path(in rect: CGRect) -> Path {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let dist = max(1, hypot(dx, dy))

        let ctrl: CGPoint
        if curved {
            let bend = min(48, dist * 0.19)
            let nx = -dy / dist
            let ny = dx / dist
            ctrl = CGPoint(
                x: (from.x + to.x) / 2 + nx * bend,
                y: (from.y + to.y) / 2 + ny * bend
            )
        } else {
            ctrl = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        }

        var path = Path()
        path.move(to: from)
        if curved {
            path.addQuadCurve(to: to, control: ctrl)
        } else {
            path.addLine(to: to)
        }

        // Open crisp V-shaped arrowhead aligned to end tangent (exact v1_ps_05 look)
        let tx = to.x - ctrl.x
        let ty = to.y - ctrl.y
        let angle = atan2(ty, tx)
        let headLen: CGFloat = min(16, max(10, dist * 0.16))
        let spread: CGFloat = 0.50

        let p1 = CGPoint(
            x: to.x - headLen * cos(angle - spread),
            y: to.y - headLen * sin(angle - spread)
        )
        let p2 = CGPoint(
            x: to.x - headLen * cos(angle + spread),
            y: to.y - headLen * sin(angle + spread)
        )
        path.move(to: p1)
        path.addLine(to: to)
        path.addLine(to: p2)
        return path
    }
}

/// Hand-drawn-feel checkmark `✓` that animates cleanly with `.trim(from: 0, to: progress)` inside visual checklists.
public struct HandDrawnCheckmarkShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + w * 0.12, y: rect.minY + h * 0.54))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + w * 0.42, y: rect.minY + h * 0.84),
            control: CGPoint(x: rect.minX + w * 0.28, y: rect.minY + h * 0.72)
        )
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + w * 0.90, y: rect.minY + h * 0.14),
            control: CGPoint(x: rect.minX + w * 0.64, y: rect.minY + h * 0.46)
        )
        return path
    }
}

/// Architectural corner-bracket reticle `[ ]` for `box` highlights.
public struct CornerBracketBoxShape: Shape {
    public let cornerLength: CGFloat
    public let radius: CGFloat

    public init(cornerLength: CGFloat = 16, radius: CGFloat = 10) {
        self.cornerLength = cornerLength
        self.radius = radius
    }

    public func path(in rect: CGRect) -> Path {
        let len = min(cornerLength, min(rect.width, rect.height) * 0.35)
        let r = min(radius, len * 0.6)
        var p = Path()

        // Top-Left
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + len))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + len, y: rect.minY))

        // Top-Right
        p.move(to: CGPoint(x: rect.maxX - len, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + len))

        // Bottom-Right
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - len))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - len, y: rect.maxY))

        // Bottom-Left
        p.move(to: CGPoint(x: rect.minX + len, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - len))

        return p
    }
}

/// Full-screen even-odd cutout mask illuminating only the rounded `spotlightRect`.
public struct SpotlightMaskShape: Shape {
    public let cutoutRect: CGRect
    public let cornerRadius: CGFloat

    public init(cutoutRect: CGRect, cornerRadius: CGFloat = 16) {
        self.cutoutRect = cutoutRect
        self.cornerRadius = cornerRadius
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        path.addRoundedRect(in: cutoutRect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
        return path
    }
}

/// Multi-stroke freehand vector sketch shape for `overlay_sketch`.
public struct FreehandSketchShape: Shape {
    public let strokes: [[CGPoint]]

    public init(strokes: [[CGPoint]]) {
        self.strokes = strokes
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        for stroke in strokes {
            guard let first = stroke.first else { continue }
            path.move(to: first)
            if stroke.count == 1 {
                path.addLine(to: CGPoint(x: first.x + 0.5, y: first.y + 0.5))
            } else if stroke.count == 2 {
                path.addLine(to: stroke[1])
            } else {
                for i in 1..<(stroke.count - 1) {
                    let mid = CGPoint(
                        x: (stroke[i].x + stroke[i + 1].x) * 0.5,
                        y: (stroke[i].y + stroke[i + 1].y) * 0.5
                    )
                    path.addQuadCurve(to: mid, control: stroke[i])
                }
                if let last = stroke.last {
                    path.addLine(to: last)
                }
            }
        }
        return path
    }
}

/// Downward-pointing triangle caret used at the bottom of Skydive's contextual dark safety confirmation popover.
public struct DownwardCaretShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Subtle dashed resize marquee flashed briefly when the user resizes a floating card ("make it way bigger").
public struct DashedResizeMarqueeOverlay: View {
    public let cornerRadius: CGFloat
    public let tint: Color

    public init(cornerRadius: CGFloat = 18, tint: Color = Color(red: 0.14, green: 0.54, blue: 1.0)) {
        self.cornerRadius = cornerRadius
        self.tint = tint
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius + 4, style: .continuous)
                .stroke(tint.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .padding(-5)

            // 4 tiny crisp resize corner handles
            GeometryReader { geo in
                let pts = [
                    CGPoint(x: -5, y: -5),
                    CGPoint(x: geo.size.width + 5, y: -5),
                    CGPoint(x: -5, y: geo.size.height + 5),
                    CGPoint(x: geo.size.width + 5, y: geo.size.height + 5)
                ]
                ForEach(0..<pts.count, id: \.self) { idx in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.white)
                        .overlay(
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .stroke(tint, lineWidth: 1.2)
                        )
                        .frame(width: 7, height: 7)
                        .position(pts[idx])
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Subtle whisper-light click ripple used ONLY in Deliberate action speed so learners can track clicks.
public struct SubtleClickRippleView: View {
    @State private var expanded: Bool = false

    public init() {}

    public var body: some View {
        Circle()
            .stroke(DesignTokens.Colors.stateSee.opacity(expanded ? 0 : 0.72), lineWidth: expanded ? 1.0 : 2.0)
            .frame(width: expanded ? 36 : 8, height: expanded ? 36 : 8)
            .onAppear {
                withAnimation(.easeOut(duration: 0.22)) {
                    expanded = true
                }
            }
    }
}
