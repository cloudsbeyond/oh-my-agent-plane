import AgentPlaneCore
import AppKit
import CoreGraphics

enum MenuBarGlyphRenderer {
    /// Renders a single 18x18pt Retina geometric status icon with STRICTLY 3 proportional sectors:
    /// - Sector total span (track amplitude) = subscription's normalized compute strength (`CU`)
    /// - Bright colored fill sweep along track = remaining deliverable compute fraction
    /// - Exhausted (0%) = 1 continuous muted coral-red empty track (never split into 2 pieces!)
    /// - Center core shape = egress & eligibility health (`●` / `◆` / `▲`)
    static func render(_ spec: MenuBarGlyphSpec) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let radius: CGFloat = 6.75
            let lineWidth: CGFloat = 2.2

            // Top gap (22°) is centered at 12 o'clock (90°):
            // 1) Kimi (↖ top-left): starts at 101° counter-clockwise
            // 2) Gap (22°)
            // 3) ChatGPT (↓ bottom): continues counter-clockwise across bottom
            // 4) Gap (22°)
            // 5) Gemini (↗ right / top-right): continues counter-clockwise ending at 79° (439°)
            let spans = spec.sectorSpansDegrees
            let gap: CGFloat = 22.0

            let kimiStart: CGFloat = 101.0
            let kimiEnd = kimiStart + CGFloat(spans.kimi)

            let chatStart = kimiEnd + gap
            let chatEnd = chatStart + CGFloat(spans.chatGPT)

            let gemStart = chatEnd + gap
            let gemEnd = gemStart + CGFloat(spans.gemini)

            drawComputeSector(cg: cg, center: center, radius: radius, lineWidth: lineWidth, startDeg: kimiStart, endDeg: kimiEnd, arc: spec.kimiArc)
            drawComputeSector(cg: cg, center: center, radius: radius, lineWidth: lineWidth, startDeg: chatStart, endDeg: chatEnd, arc: spec.chatGPTArc)
            drawComputeSector(cg: cg, center: center, radius: radius, lineWidth: lineWidth, startDeg: gemStart, endDeg: gemEnd, arc: spec.geminiArc)

            drawCenterCore(cg: cg, center: center, shape: spec.coreShape)
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func drawComputeSector(
        cg: CGContext,
        center: CGPoint,
        radius: CGFloat,
        lineWidth: CGFloat,
        startDeg: CGFloat,
        endDeg: CGFloat,
        arc: MenuBarArcSpec
    ) {
        let span = max(endDeg - startDeg, 8.0)

        // 1. Base capacity track (1 continuous arc representing total subscription compute capacity)
        cg.saveGState()
        cg.setLineCap(.round)
        cg.setLineWidth(lineWidth)
        let trackPath = CGMutablePath()
        trackPath.addArc(center: center, radius: radius, startAngle: rad(startDeg), endAngle: rad(endDeg), clockwise: false)
        cg.setStrokeColor(trackColor(for: arc.state).cgColor)
        cg.addPath(trackPath)
        cg.strokePath()
        cg.restoreGState()

        // 2. Active remaining compute sweep overlaid along the track
        guard arc.state != .exhausted, arc.state != .inactive, arc.fillFraction > 0.01 else {
            return
        }
        let activeSweep = min(span, max(span * CGFloat(arc.fillFraction), min(10.0, span)))
        let fillEnd = startDeg + activeSweep

        cg.saveGState()
        cg.setLineCap(.round)
        cg.setLineWidth(lineWidth + 0.15)
        let fillPath = CGMutablePath()
        fillPath.addArc(center: center, radius: radius, startAngle: rad(startDeg), endAngle: rad(fillEnd), clockwise: false)
        cg.setStrokeColor(activeColor(for: arc.state).cgColor)
        cg.addPath(fillPath)
        cg.strokePath()
        cg.restoreGState()
    }

    private static func drawCenterCore(cg: CGContext, center: CGPoint, shape: MenuBarCoreShape) {
        cg.saveGState()
        switch shape {
        case .circleHealthy:
            let r: CGFloat = 2.45
            cg.setFillColor(NSColor(calibratedRed: 0.08, green: 0.75, blue: 0.56, alpha: 1.0).cgColor)
            cg.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))

        case .diamondDegraded:
            let r: CGFloat = 3.05
            let path = CGMutablePath()
            path.move(to: CGPoint(x: center.x, y: center.y + r))
            path.addLine(to: CGPoint(x: center.x + r, y: center.y))
            path.addLine(to: CGPoint(x: center.x, y: center.y - r))
            path.addLine(to: CGPoint(x: center.x - r, y: center.y))
            path.closeSubpath()
            cg.setFillColor(NSColor(calibratedRed: 0.96, green: 0.62, blue: 0.08, alpha: 1.0).cgColor)
            cg.addPath(path)
            cg.fillPath()

        case .triangleAlert:
            let r: CGFloat = 3.25
            let path = CGMutablePath()
            path.move(to: CGPoint(x: center.x, y: center.y + r))
            path.addLine(to: CGPoint(x: center.x + r * 0.92, y: center.y - r * 0.72))
            path.addLine(to: CGPoint(x: center.x - r * 0.92, y: center.y - r * 0.72))
            path.closeSubpath()
            cg.setFillColor(NSColor(calibratedRed: 0.94, green: 0.27, blue: 0.27, alpha: 1.0).cgColor)
            cg.addPath(path)
            cg.fillPath()

        case .dotLoading:
            let r: CGFloat = 1.9
            cg.setFillColor(NSColor.secondaryLabelColor.withAlphaComponent(0.55).cgColor)
            cg.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        }
        cg.restoreGState()
    }

    private static func trackColor(for state: MenuBarArcState) -> NSColor {
        switch state {
        case .exhausted:
            // Single continuous coral-red empty reservoir track (distinct without splitting into 2 arcs)
            return NSColor(calibratedRed: 0.94, green: 0.27, blue: 0.27, alpha: 0.48)
        case .inactive:
            return NSColor.labelColor.withAlphaComponent(0.16)
        case .abundant, .balanced, .throttled:
            return NSColor.labelColor.withAlphaComponent(0.18)
        }
    }

    private static func activeColor(for state: MenuBarArcState) -> NSColor {
        switch state {
        case .abundant:
            return NSColor(calibratedRed: 0.07, green: 0.74, blue: 0.52, alpha: 1.0)
        case .balanced:
            return NSColor(calibratedRed: 0.22, green: 0.54, blue: 0.96, alpha: 1.0)
        case .throttled:
            return NSColor(calibratedRed: 0.96, green: 0.62, blue: 0.08, alpha: 1.0)
        case .exhausted:
            return NSColor(calibratedRed: 0.94, green: 0.27, blue: 0.27, alpha: 1.0)
        case .inactive:
            return NSColor.secondaryLabelColor.withAlphaComponent(0.32)
        }
    }

    private static func rad(_ degrees: CGFloat) -> CGFloat {
        degrees * .pi / 180.0
    }
}
