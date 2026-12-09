import Foundation
import SwiftUI
import BabyLogKit

/// Draws one bundled Phosphor regular SVG. The file stays in the app; nothing is downloaded at runtime.
/// The path is fitted into the view. The source coordinates are a 256-point box, so drawing them raw
/// paints far outside a small icon.
struct BundledIcon: View {
    var name: String
    var color: Color

    private static let cacheLock = NSLock()
    private static var pathCache: [String: Path] = [:]

    var body: some View {
        if let path = BundledIcon.path(named: name) {
            FittedIcon(source: path)
                .fill(color)
        } else {
            Circle().stroke(color, lineWidth: 1.5)
        }
    }

    static func path(named name: String) -> Path? {
        cacheLock.lock()
        if let cached = pathCache[name] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        guard let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "Icons")
                ?? Bundle.main.url(forResource: name, withExtension: "svg") else { return nil }
        guard let text = try? String(contentsOf: url),
              let match = text.range(of: #"d="([^"]+)""#, options: .regularExpression) else { return nil }
        let raw = text[match]
        let d = raw.dropFirst(3).dropLast()
        let parsed = SVGPath(source: String(d)).path()

        cacheLock.lock()
        pathCache[name] = parsed
        cacheLock.unlock()
        return parsed
    }
}

struct SVGPath {
    var source: String

    func path() -> Path {
        var path = Path()
        let tokens = SVGPath.tokens(source)
        var index = 0
        var command: Character = "M"
        var current = CGPoint.zero
        var start = CGPoint.zero
        var cubicControl = CGPoint.zero
        var quadControl = CGPoint.zero

        func number() -> CGFloat? {
            guard index < tokens.count else { return nil }
            if let value = Double(tokens[index]) {
                index += 1
                return CGFloat(value)
            }
            return nil
        }
        func point(relative: Bool) -> CGPoint? {
            guard let x = number(), let y = number() else { return nil }
            return relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
        }

        while index < tokens.count {
            if tokens[index].count == 1, let letter = tokens[index].first, letter.isLetter {
                command = letter
                index += 1
            }
            let relative = command.isLowercase
            switch command.lowercased().first {
            case "m":
                guard let next = point(relative: relative) else { return path }
                path.move(to: next)
                current = next
                start = next
                command = relative ? "l" : "L"
            case "l":
                guard let next = point(relative: relative) else { return path }
                path.addLine(to: next)
                current = next
            case "h":
                guard let x = number() else { return path }
                current.x = relative ? current.x + x : x
                path.addLine(to: current)
            case "v":
                guard let y = number() else { return path }
                current.y = relative ? current.y + y : y
                path.addLine(to: current)
            case "c":
                guard let c1 = point(relative: relative), let c2 = point(relative: relative), let end = point(relative: relative) else { return path }
                path.addCurve(to: end, control1: c1, control2: c2)
                cubicControl = c2
                current = end
            case "s":
                guard let c2 = point(relative: relative), let end = point(relative: relative) else { return path }
                let c1 = CGPoint(x: 2 * current.x - cubicControl.x, y: 2 * current.y - cubicControl.y)
                path.addCurve(to: end, control1: c1, control2: c2)
                cubicControl = c2
                current = end
            case "q":
                guard let control = point(relative: relative), let end = point(relative: relative) else { return path }
                path.addQuadCurve(to: end, control: control)
                quadControl = control
                current = end
            case "t":
                guard let end = point(relative: relative) else { return path }
                let control = CGPoint(x: 2 * current.x - quadControl.x, y: 2 * current.y - quadControl.y)
                path.addQuadCurve(to: end, control: control)
                quadControl = control
                current = end
            case "a":
                guard let rx = number(), let ry = number(), let rotation = number(), let large = number(), let sweep = number(), let end = point(relative: relative) else { return path }
                path.addEllipticalArc(from: current, to: end, rx: rx, ry: ry, rotationDegrees: rotation, large: large != 0, sweep: sweep != 0)
                current = end
            case "z":
                path.closeSubpath()
                current = start
            default:
                index += 1
            }
            cubicControl = command.lowercased() == "c" || command.lowercased() == "s" ? cubicControl : current
            quadControl = command.lowercased() == "q" || command.lowercased() == "t" ? quadControl : current
        }
        return path
    }
}

/// Scales a 256-point icon path into whatever rectangle SwiftUI proposes.
private struct FittedIcon: Shape {
    var source: Path

    func path(in rect: CGRect) -> Path {
        let placement = IconPlacement.fitting(into: rect.width, height: rect.height)
        let transform = CGAffineTransform(
            a: placement.scale, b: 0, c: 0, d: placement.scale,
            tx: placement.originX, ty: placement.originY
        )
        return source.applying(transform)
    }
}

private extension SVGPath {
    static func tokens(_ source: String) -> [String] {
        var tokens: [String] = []
        var number = ""
        func flush() {
            if !number.isEmpty { tokens.append(number); number = "" }
        }
        for character in source {
            if (character == "e" || character == "E") && !number.isEmpty && !number.contains("e") && !number.contains("E") {
                number.append(character)
            } else if character.isLetter {
                flush()
                tokens.append(String(character))
            } else if (character == "-" || character == "+") && !number.isEmpty && number.last != "e" && number.last != "E" {
                flush()
                number.append(character)
            } else if character == "." && number.contains(".") {
                flush()
                number.append(character)
            } else if character == "," || character.isWhitespace {
                flush()
            } else {
                number.append(character)
            }
        }
        flush()
        return tokens
    }
}

private extension Path {
    /// Converts an SVG elliptical arc (W3C SVG 1.1 Appendix F.6.5/F.6.6) into <= 90-degree cubic Bezier segments.
    mutating func addEllipticalArc(
        from start: CGPoint,
        to end: CGPoint,
        rx rawRX: CGFloat,
        ry rawRY: CGFloat,
        rotationDegrees: CGFloat,
        large: Bool,
        sweep: Bool
    ) {
        let dx = start.x - end.x
        let dy = start.y - end.y
        guard abs(dx) > 1e-6 || abs(dy) > 1e-6 else { return }

        var rxD = abs(Double(rawRX))
        var ryD = abs(Double(rawRY))
        guard rxD > 1e-6, ryD > 1e-6 else {
            addLine(to: end)
            return
        }

        let phi = Double(rotationDegrees.truncatingRemainder(dividingBy: 360)) * .pi / 180.0
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)

        let halfDX = Double(dx) / 2.0
        let halfDY = Double(dy) / 2.0
        let x1p = cosPhi * halfDX + sinPhi * halfDY
        let y1p = -sinPhi * halfDX + cosPhi * halfDY

        let lambda = (x1p * x1p) / (rxD * rxD) + (y1p * y1p) / (ryD * ryD)
        if lambda > 1.0 {
            let scale = sqrt(lambda)
            rxD *= scale
            ryD *= scale
        }

        let rx2 = rxD * rxD
        let ry2 = ryD * ryD
        let x1p2 = x1p * x1p
        let y1p2 = y1p * y1p
        let numerator = max(0.0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2)
        let denominator = rx2 * y1p2 + ry2 * x1p2
        var factor = denominator > 1e-12 ? sqrt(numerator / denominator) : 0.0
        if large == sweep { factor = -factor }

        let cxp = factor * (rxD * y1p / ryD)
        let cyp = factor * (-ryD * x1p / rxD)
        let midX = Double(start.x + end.x) / 2.0
        let midY = Double(start.y + end.y) / 2.0
        let cx = cosPhi * cxp - sinPhi * cyp + midX
        let cy = sinPhi * cxp + cosPhi * cyp + midY

        func vectorAngle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let dot = ux * vx + uy * vy
            let mag = hypot(ux, uy) * hypot(vx, vy)
            let clamped = mag > 1e-12 ? max(-1.0, min(1.0, dot / mag)) : 1.0
            let angle = acos(clamped)
            return (ux * vy - uy * vx) < 0 ? -angle : angle
        }

        let ux = (x1p - cxp) / rxD
        let uy = (y1p - cyp) / ryD
        let vx = (-x1p - cxp) / rxD
        let vy = (-y1p - cyp) / ryD

        let theta1 = vectorAngle(1.0, 0.0, ux, uy)
        var deltaTheta = vectorAngle(ux, uy, vx, vy)
        if !sweep, deltaTheta > 0 {
            deltaTheta -= 2.0 * .pi
        } else if sweep, deltaTheta < 0 {
            deltaTheta += 2.0 * .pi
        }

        let segments = max(1, Int(ceil(abs(deltaTheta) / (.pi / 2.0))))
        let step = deltaTheta / Double(segments)
        let alpha = (4.0 / 3.0) * tan(step / 4.0)

        func mapPoint(_ px: Double, _ py: Double) -> CGPoint {
            CGPoint(
                x: cosPhi * rxD * px - sinPhi * ryD * py + cx,
                y: sinPhi * rxD * px + cosPhi * ryD * py + cy
            )
        }

        var angle = theta1
        for _ in 0..<segments {
            let nextAngle = angle + step
            let c1 = cos(angle), s1 = sin(angle)
            let c2 = cos(nextAngle), s2 = sin(nextAngle)
            let p1 = mapPoint(c1 - alpha * s1, s1 + alpha * c1)
            let p2 = mapPoint(c2 + alpha * s2, s2 - alpha * c2)
            let dest = mapPoint(c2, s2)
            addCurve(to: dest, control1: p1, control2: p2)
            angle = nextAngle
        }
    }
}
