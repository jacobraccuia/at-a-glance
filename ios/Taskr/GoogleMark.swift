import SwiftUI

enum GoogleGlyph {
    static func path(from d: String) -> Path {
        var path = Path()
        let tokens = tokenize(d)
        var i = 0
        var cx: CGFloat = 0
        var cy: CGFloat = 0
        var start = CGPoint.zero
        func num() -> CGFloat {
            let value = CGFloat(Double(tokens[i]) ?? 0)
            i += 1
            return value
        }
        while i < tokens.count {
            let op = tokens[i]
            i += 1
            switch op {
            case "M":
                cx = num(); cy = num()
                path.move(to: CGPoint(x: cx, y: cy))
                start = CGPoint(x: cx, y: cy)
            case "L":
                cx = num(); cy = num()
                path.addLine(to: CGPoint(x: cx, y: cy))
            case "H":
                cx = num()
                path.addLine(to: CGPoint(x: cx, y: cy))
            case "V":
                cy = num()
                path.addLine(to: CGPoint(x: cx, y: cy))
            case "h":
                cx += num()
                path.addLine(to: CGPoint(x: cx, y: cy))
            case "l":
                cx += num(); cy += num()
                path.addLine(to: CGPoint(x: cx, y: cy))
            case "C":
                while i < tokens.count, Double(tokens[i]) != nil {
                    let x1 = num(), y1 = num(), x2 = num(), y2 = num(), x = num(), y = num()
                    path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
                    cx = x; cy = y
                }
            case "c":
                while i < tokens.count, Double(tokens[i]) != nil {
                    let x1 = cx + num(), y1 = cy + num()
                    let x2 = cx + num(), y2 = cy + num()
                    let x = cx + num(), y = cy + num()
                    path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
                    cx = x; cy = y
                }
            case "Z", "z":
                path.closeSubpath()
                cx = start.x; cy = start.y
            default:
                break
            }
        }
        return path
    }

    private static func tokenize(_ d: String) -> [String] {
        var out: [String] = []
        var number = ""
        func flush() {
            if !number.isEmpty { out.append(number); number = "" }
        }
        for ch in d {
            if ch.isLetter {
                flush()
                out.append(String(ch))
            } else if ch == "-" && !number.isEmpty {
                flush()
                number.append(ch)
            } else if ch == "," || ch.isWhitespace {
                flush()
            } else {
                number.append(ch)
            }
        }
        flush()
        return out
    }
}

struct GoogleMark: View {
    private static let yellow = "M43.611,20.083H42V20H24v8h11.303c-1.649,4.657-6.08,8-11.303,8c-6.627,0-12-5.373-12-12c0-6.627,5.373-12,12-12c3.059,0,5.842,1.154,7.961,3.039l5.657-5.657C34.046,6.053,29.268,4,24,4C12.955,4,4,12.955,4,24c0,11.045,8.955,20,20,20c11.045,0,20-8.955,20-20C44,22.659,43.862,21.35,43.611,20.083z"
    private static let red = "M6.306,14.691l6.571,4.819C14.655,15.108,18.961,12,24,12c3.059,0,5.842,1.154,7.961,3.039l5.657-5.657C34.046,6.053,29.268,4,24,4C16.318,4,9.656,8.337,6.306,14.691z"
    private static let green = "M24,44c5.166,0,9.86-1.977,13.409-5.192l-6.19-5.238C29.211,35.091,26.715,36,24,36c-5.202,0-9.619-3.317-11.283-7.946l-6.522,5.025C9.505,39.556,16.227,44,24,44z"
    private static let blue = "M43.611,20.083H42V20H24v8h11.303c-0.792,2.237-2.231,4.166-4.087,5.571c0.001-0.001,0.002-0.001,0.003-0.002l6.19,5.238C36.971,39.205,44,34,44,24C44,22.659,43.862,21.35,43.611,20.083z"

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 48
            let transform = CGAffineTransform(scaleX: scale, y: scale)
            func draw(_ d: String, _ color: Color) {
                context.fill(GoogleGlyph.path(from: d).applying(transform), with: .color(color))
            }
            draw(Self.yellow, Color(red: 1, green: 0.757, blue: 0.027))
            draw(Self.red, Color(red: 1, green: 0.239, blue: 0))
            draw(Self.green, Color(red: 0.298, green: 0.686, blue: 0.314))
            draw(Self.blue, Color(red: 0.098, green: 0.463, blue: 0.824))
        }
    }
}

struct GoogleSignInButton: View {
    var busy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                GoogleMark()
                    .frame(width: 18, height: 18)
                Text("Sign in with Google")
                    .font(.body.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Color.white)
            .foregroundStyle(Color(red: 0.22, green: 0.25, blue: 0.29))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(red: 0.82, green: 0.84, blue: 0.86)))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}
