import SwiftUI

/// Logarithmic 20 Hz - 20 kHz EQ magnitude curve matching the live BassDSPProcessor filters.
public struct EQCurveView: View {
    public let parameters: DSPParameters
    public let sampleRate: Double
    public let isEngineActive: Bool

    private let minFreq: Double = 20.0
    private let maxFreq: Double = 20000.0
    private let minDB: Double = -12.0
    private let maxDB: Double = 20.0

    public init(parameters: DSPParameters, sampleRate: Double = 48000.0, isEngineActive: Bool) {
        self.parameters = parameters
        self.sampleRate = sampleRate
        self.isEngineActive = isEngineActive
    }

    public var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 10, h > 10 else { return }

            let padTop: CGFloat = 8
            let padBottom: CGFloat = 15
            let plotHeight = h - padTop - padBottom

            func xForFreq(_ f: Double) -> CGFloat {
                let norm = (log10(f) - log10(minFreq)) / (log10(maxFreq) - log10(minFreq))
                return CGFloat(norm) * w
            }

            func yForDB(_ db: Double) -> CGFloat {
                let clamped = min(max(db, minDB), maxDB)
                let norm = (clamped - minDB) / (maxDB - minDB)
                return padTop + plotHeight * CGFloat(1.0 - norm)
            }

            // Horizontal dB grid lines
            let dbLines: [Double] = [-6, 0, 6, 12]
            for db in dbLines {
                let y = yForDB(db)
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: w, y: y))
                let isZero = abs(db) < 0.1
                context.stroke(
                    line,
                    with: .color(Color.white.opacity(isZero ? 0.22 : 0.08)),
                    lineWidth: isZero ? 1.0 : 0.6
                )
            }

            // Vertical frequency grid lines
            let freqMarks: [(Double, String)] = [
                (30, "30"),
                (60, "60"),
                (120, "120"),
                (250, "250"),
                (1000, "1k"),
                (5000, "5k"),
                (15000, "15k")
            ]

            for (freq, label) in freqMarks {
                let x = xForFreq(freq)
                var vLine = Path()
                vLine.move(to: CGPoint(x: x, y: padTop))
                vLine.addLine(to: CGPoint(x: x, y: padTop + plotHeight))
                context.stroke(vLine, with: .color(Color.white.opacity(0.07)), lineWidth: 0.6)

                let text = Text(label)
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.42))
                context.draw(text, at: CGPoint(x: x, y: h - 6))
            }

            // Cutoff frequency vertical marker
            let cutoffX = xForFreq(parameters.bassFrequencyHz)
            var cutoffPath = Path()
            cutoffPath.move(to: CGPoint(x: cutoffX, y: padTop))
            cutoffPath.addLine(to: CGPoint(x: cutoffX, y: padTop + plotHeight))
            context.stroke(
                cutoffPath,
                with: .color(Color.cyan.opacity(0.35)),
                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
            )

            // Compute curve points
            let steps = 110
            var curvePath = Path()
            var fillPath = Path()
            let zeroY = yForDB(0.0)

            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let freq = minFreq * pow(maxFreq / minFreq, t)
                let db = BassDSPProcessor.totalMagnitudeDB(
                    atFrequency: freq,
                    sampleRate: sampleRate,
                    parameters: parameters
                )
                let pt = CGPoint(x: CGFloat(t) * w, y: yForDB(db))
                if i == 0 {
                    curvePath.move(to: pt)
                    fillPath.move(to: CGPoint(x: pt.x, y: zeroY))
                    fillPath.addLine(to: pt)
                } else {
                    curvePath.addLine(to: pt)
                    fillPath.addLine(to: pt)
                }
            }
            fillPath.addLine(to: CGPoint(x: w, y: zeroY))
            fillPath.closeSubpath()

            let accentTop = isEngineActive && parameters.isEnabled
                ? Color(red: 0.25, green: 0.85, blue: 0.95)
                : Color.gray
            let accentBottom = isEngineActive && parameters.isEnabled
                ? Color(red: 0.35, green: 0.45, blue: 0.98)
                : Color.gray

            context.fill(
                fillPath,
                with: .linearGradient(
                    Gradient(colors: [accentTop.opacity(0.34), accentBottom.opacity(0.04)]),
                    startPoint: CGPoint(x: 0, y: padTop),
                    endPoint: CGPoint(x: 0, y: padTop + plotHeight)
                )
            )

            context.stroke(
                curvePath,
                with: .linearGradient(
                    Gradient(colors: [accentTop, accentBottom]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: w, y: 0)
                ),
                style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(height: 84)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.35))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.09), lineWidth: 1)
                )
        )
    }
}
