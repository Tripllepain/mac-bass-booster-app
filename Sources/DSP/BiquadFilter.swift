import Foundation

/// Normalized biquad filter coefficients (where a0 == 1.0).
public struct BiquadCoefficients: Equatable, Sendable {
    public let b0: Double
    public let b1: Double
    public let b2: Double
    public let a1: Double
    public let a2: Double

    public static let identity = BiquadCoefficients(
        b0: 1.0,
        b1: 0.0,
        b2: 0.0,
        a1: 0.0,
        a2: 0.0
    )

    public init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
    }

    private static func normalized(
        b0: Double,
        b1: Double,
        b2: Double,
        a0: Double,
        a1: Double,
        a2: Double
    ) -> BiquadCoefficients {
        let invA0 = abs(a0) > 1e-18 ? (1.0 / a0) : 1.0
        return BiquadCoefficients(
            b0: b0 * invA0,
            b1: b1 * invA0,
            b2: b2 * invA0,
            a1: a1 * invA0,
            a2: a2 * invA0
        )
    }

    private static func clampedFrequency(_ frequency: Double, sampleRate: Double) -> Double {
        let sr = max(sampleRate, 8000.0)
        let upper = min(sr * 0.45, 20000.0)
        return min(max(frequency, 10.0), max(10.0, upper))
    }

    /// RBJ Audio EQ Cookbook Low-Shelf filter.
    public static func lowShelf(
        sampleRate: Double,
        frequency: Double,
        gainDB: Double,
        slope: Double = 0.85
    ) -> BiquadCoefficients {
        if abs(gainDB) < 1e-6 {
            return .identity
        }

        let sr = max(sampleRate, 8000.0)
        let freq = clampedFrequency(frequency, sampleRate: sr)
        let A = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * freq / sr
        let cosW = cos(w0)
        let sinW = sin(w0)
        let s = min(max(slope, 0.1), 2.0)

        let term = max(0.0, (A + 1.0 / A) * (1.0 / s - 1.0) + 2.0)
        let alpha = (sinW / 2.0) * sqrt(term)
        let twoSqrtAAlpha = 2.0 * sqrt(A) * alpha

        let b0 = A * ((A + 1.0) - (A - 1.0) * cosW + twoSqrtAAlpha)
        let b1 = 2.0 * A * ((A - 1.0) - (A + 1.0) * cosW)
        let b2 = A * ((A + 1.0) - (A - 1.0) * cosW - twoSqrtAAlpha)
        let a0 = (A + 1.0) + (A - 1.0) * cosW + twoSqrtAAlpha
        let a1 = -2.0 * ((A - 1.0) + (A + 1.0) * cosW)
        let a2 = (A + 1.0) + (A - 1.0) * cosW - twoSqrtAAlpha

        return normalized(b0: b0, b1: b1, b2: b2, a0: a0, a1: a1, a2: a2)
    }

    /// RBJ Audio EQ Cookbook Peaking EQ filter.
    public static func peakingEQ(
        sampleRate: Double,
        frequency: Double,
        gainDB: Double,
        q: Double
    ) -> BiquadCoefficients {
        if abs(gainDB) < 1e-6 {
            return .identity
        }

        let sr = max(sampleRate, 8000.0)
        let freq = clampedFrequency(frequency, sampleRate: sr)
        let A = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * freq / sr
        let cosW = cos(w0)
        let sinW = sin(w0)
        let alpha = sinW / (2.0 * max(0.05, q))

        let b0 = 1.0 + alpha * A
        let b1 = -2.0 * cosW
        let b2 = 1.0 - alpha * A
        let a0 = 1.0 + alpha / A
        let a1 = -2.0 * cosW
        let a2 = 1.0 - alpha / A

        return normalized(b0: b0, b1: b1, b2: b2, a0: a0, a1: a1, a2: a2)
    }

    /// RBJ Audio EQ Cookbook High-Pass filter (default Butterworth Q = 1/sqrt(2)).
    public static func highPass(
        sampleRate: Double,
        frequency: Double,
        q: Double = 0.7071067811865476
    ) -> BiquadCoefficients {
        let sr = max(sampleRate, 8000.0)
        let freq = clampedFrequency(frequency, sampleRate: sr)
        let w0 = 2.0 * Double.pi * freq / sr
        let cosW = cos(w0)
        let sinW = sin(w0)
        let alpha = sinW / (2.0 * max(0.05, q))

        let b0 = (1.0 + cosW) * 0.5
        let b1 = -(1.0 + cosW)
        let b2 = (1.0 + cosW) * 0.5
        let a0 = 1.0 + alpha
        let a1 = -2.0 * cosW
        let a2 = 1.0 - alpha

        return normalized(b0: b0, b1: b1, b2: b2, a0: a0, a1: a1, a2: a2)
    }

    /// Exact steady-state magnitude response in dB at frequency f (Hz).
    public func magnitudeDB(atFrequency f: Double, sampleRate: Double) -> Double {
        let sr = max(sampleRate, 8000.0)
        let freq = min(max(f, 1.0), sr * 0.499)
        let w = 2.0 * Double.pi * freq / sr

        let cos1 = cos(w)
        let sin1 = -sin(w)
        let cos2 = cos(2.0 * w)
        let sin2 = -sin(2.0 * w)

        let numRe = b0 + b1 * cos1 + b2 * cos2
        let numIm = b1 * sin1 + b2 * sin2
        let denRe = 1.0 + a1 * cos1 + a2 * cos2
        let denIm = a1 * sin1 + a2 * sin2

        let numMagSq = numRe * numRe + numIm * numIm
        let denMagSq = max(1e-30, denRe * denRe + denIm * denIm)
        return 10.0 * log10(max(1e-30, numMagSq / denMagSq))
    }
}

/// Transposed Direct Form II biquad state for a single channel.
public struct BiquadState: Sendable {
    public var z1: Double = 0.0
    public var z2: Double = 0.0

    public init() {}

    @inline(__always)
    public mutating func process(_ x: Double, _ c: BiquadCoefficients) -> Double {
        let y = c.b0 * x + z1
        var nextZ1 = c.b1 * x - c.a1 * y + z2
        var nextZ2 = c.b2 * x - c.a2 * y

        // Flush denormals to zero to avoid CPU spikes on silence tails.
        if abs(nextZ1) < 1e-24 { nextZ1 = 0.0 }
        if abs(nextZ2) < 1e-24 { nextZ2 = 0.0 }

        z1 = nextZ1
        z2 = nextZ2
        return y
    }

    public mutating func reset() {
        z1 = 0.0
        z2 = 0.0
    }
}

/// Stereo biquad filter pairing left and right channel states with shared coefficients.
public struct StereoBiquad: Sendable {
    public var left = BiquadState()
    public var right = BiquadState()
    public var coefficients: BiquadCoefficients = .identity

    public init(coefficients: BiquadCoefficients = .identity) {
        self.coefficients = coefficients
    }

    @inline(__always)
    public mutating func process(left inL: Double, right inR: Double) -> (Double, Double) {
        let outL = left.process(inL, coefficients)
        let outR = right.process(inR, coefficients)
        return (outL, outR)
    }

    public mutating func reset() {
        left.reset()
        right.reset()
    }
}
