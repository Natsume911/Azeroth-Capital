import SwiftUI

/// One of the illustrations of empty pages, drawn from the paths of
/// IllustrationData.swift (written by scripts/gen-illustrations.py: the
/// same drawings as the Windows app's SVG files). Thin gold lines, the
/// details fainter; quieter on paper than on obsidian.
struct IllustrationView: View {
    let art: Illustration
    var size: CGFloat = 112
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let style = StrokeStyle(lineWidth: Illustration.stroke * size / Illustration.box, lineCap: .round, lineJoin: .round)
        ZStack {
            IllustrationShape(commands: art.lines).stroke(Color.gold, style: style)
            IllustrationShape(commands: art.details).stroke(Color.gold, style: style).opacity(Illustration.faintOpacity)
        }
        .frame(width: size, height: size)
        .opacity(scheme == .dark ? 0.9 : 0.7)
        .accessibilityHidden(true)
    }
}

/// A drawing's lines as a shape: moves, lines and curves (M, L, C, Q, Z)
/// with absolute coordinates on the illustration's square, scaled to the
/// frame and centred in it.
struct IllustrationShape: Shape {
    let commands: String

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / Illustration.box
        let dx = rect.midX - Illustration.box * scale / 2
        let dy = rect.midY - Illustration.box * scale / 2
        let tokens = commands.split(separator: " ")
        var path = Path()
        var i = 0
        // The point whose two coordinates start `k` tokens after the command.
        func point(_ k: Int) -> CGPoint {
            guard i + k + 1 < tokens.count, let x = Double(tokens[i + k]), let y = Double(tokens[i + k + 1]) else { return .zero }
            return CGPoint(x: dx + CGFloat(x) * scale, y: dy + CGFloat(y) * scale)
        }
        while i < tokens.count {
            switch tokens[i] {
            case "M":
                path.move(to: point(1))
                i += 3
            case "L":
                path.addLine(to: point(1))
                i += 3
            case "Q":
                path.addQuadCurve(to: point(3), control: point(1))
                i += 5
            case "C":
                path.addCurve(to: point(5), control1: point(1), control2: point(3))
                i += 7
            case "Z":
                path.closeSubpath()
                i += 1
            default:
                i += 1
            }
        }
        return path
    }
}
