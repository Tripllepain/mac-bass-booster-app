import Foundation
import os

/// User-configurable parameters for the real-time bass enhancement chain.
public struct DSPParameters: Equatable, Codable, Sendable {
    public var isEnabled: Bool
    public var bassGainDB: Double
    public var bassFrequencyHz: Double
    public var subPunchDB: Double
    public var antiMudEnabled: Bool
    public var limiterEnabled: Bool
    public var preampDB: Double
    public var hpfFrequencyHz: Double

    public static let `default` = DSPParameters(
        isEnabled: true,
        bassGainDB: 7.0,
        bassFrequencyHz: 85.0,
        subPunchDB: 2.5,
        antiMudEnabled: false,
        limiterEnabled: true,
        preampDB: -2.0,
        hpfFrequencyHz: 28.0
    )

    public init(
        isEnabled: Bool = true,
        bassGainDB: Double = 7.0,
        bassFrequencyHz: Double = 85.0,
        subPunchDB: Double = 2.5,
        antiMudEnabled: Bool = false,
        limiterEnabled: Bool = true,
        preampDB: Double = -2.0,
        hpfFrequencyHz: Double = 28.0
    ) {
        self.isEnabled = isEnabled
        self.bassGainDB = min(max(bassGainDB, 0.0), 15.0)
        self.bassFrequencyHz = min(max(bassFrequencyHz, 45.0), 180.0)
        self.subPunchDB = min(max(subPunchDB, 0.0), 8.0)
        self.antiMudEnabled = antiMudEnabled
        self.limiterEnabled = limiterEnabled
        self.preampDB = min(max(preampDB, -12.0), 0.0)
        self.hpfFrequencyHz = min(max(hpfFrequencyHz, 15.0), 80.0)
    }
}

/// Curated presets for different headphones, speakers, and music genres.
public enum BassPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case flat
    case warm
    case deepBass
    case club
    case macbook
    case extreme

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .flat: return "Flat"
        case .warm: return "Warm"
        case .deepBass: return "Deep Bass"
        case .club: return "Club / Trap"
        case .macbook: return "Mac Speakers"
        case .extreme: return "Extreme"
        }
    }

    public var parameters: DSPParameters {
        switch self {
        case .flat:
            return DSPParameters(
                isEnabled: true,
                bassGainDB: 0.0,
                bassFrequencyHz: 85.0,
                subPunchDB: 0.0,
                antiMudEnabled: false,
                limiterEnabled: true,
                preampDB: 0.0,
                hpfFrequencyHz: 25.0
            )
        case .warm:
            return DSPParameters(
                isEnabled: true,
                bassGainDB: 4.0,
                bassFrequencyHz: 100.0,
                subPunchDB: 1.0,
                antiMudEnabled: false,
                limiterEnabled: true,
                preampDB: -1.0,
                hpfFrequencyHz: 25.0
            )
        case .deepBass:
            return DSPParameters(
                isEnabled: true,
                bassGainDB: 8.0,
                bassFrequencyHz: 80.0,
                subPunchDB: 3.0,
                antiMudEnabled: false,
                limiterEnabled: true,
                preampDB: -2.0,
                hpfFrequencyHz: 28.0
            )
        case .club:
            return DSPParameters(
                isEnabled: true,
                bassGainDB: 11.0,
                bassFrequencyHz: 90.0,
                subPunchDB: 5.0,
                antiMudEnabled: true,
                limiterEnabled: true,
                preampDB: -3.0,
                hpfFrequencyHz: 30.0
            )
        case .macbook:
            return DSPParameters(
                isEnabled: true,
                bassGainDB: 6.0,
                bassFrequencyHz: 110.0,
                subPunchDB: 2.0,
                antiMudEnabled: true,
                limiterEnabled: true,
                preampDB: -1.5,
                hpfFrequencyHz: 55.0
            )
        case .extreme:
            return DSPParameters(
                isEnabled: true,
                bassGainDB: 15.0,
                bassFrequencyHz: 85.0,
                subPunchDB: 6.0,
                antiMudEnabled: true,
                limiterEnabled: true,
                preampDB: -4.0,
                hpfFrequencyHz: 30.0
            )
        }
    }
}

/// Live audio telemetry snapshot published from the DSP processor to the UI.
public struct MeterSnapshot: Equatable, Sendable {
    public var outputPeak: Float
    public var bassEnergy: Float
    public var gainReductionDB: Float
    public var isReceivingAudio: Bool

    public static let zero = MeterSnapshot(
        outputPeak: 0.0,
        bassEnergy: 0.0,
        gainReductionDB: 0.0,
        isReceivingAudio: false
    )

    public init(
        outputPeak: Float,
        bassEnergy: Float,
        gainReductionDB: Float,
        isReceivingAudio: Bool
    ) {
        self.outputPeak = outputPeak
        self.bassEnergy = bassEnergy
        self.gainReductionDB = gainReductionDB
        self.isReceivingAudio = isReceivingAudio
    }
}

/// Real-time stereo bass DSP processor. All hot-path methods perform zero heap allocations.
public struct BassDSPProcessor: Sendable {
    public private(set) var sampleRate: Double
    public private(set) var parameters: DSPParameters

    private var hpfFilter = StereoBiquad()
    private var lowShelfFilter = StereoBiquad()
    private var subPunchFilter = StereoBiquad()
    private var antiMudFilter = StereoBiquad()

    private var targetPreampLinear: Double = 1.0
    private var currentPreampLinear: Double = 1.0

    // Lookahead peak-hold limiter state (zero-alloc fixed ring buffers)
    private static let maxLookaheadSamples: Int = 512
    private static let limiterCeiling: Double = 0.90 // -0.9 dBFS headroom for Bluetooth AAC encoders

    private var delayL: [Double]
    private var delayR: [Double]
    private var delayWriteIndex: Int = 0
    private var lookaheadSamples: Int = 144
    private var holdSamples: Int = 720
    private var limiterEnv: Double = 0.0
    private var limiterHoldCounter: Int = 0
    private var limiterReleaseCoeff: Double = 0.0
    private var currentLimiterGain: Double = 1.0
    private var limiterGainAttackCoeff: Double = 0.0
    private var limiterGainReleaseCoeff: Double = 0.0

    // Bass energy detector (1-pole LPF ~120 Hz on output)
    private var bassEnergyLPF: Double = 0.0
    private var bassEnergyLPFCoeff: Double = 0.0

    // Click-free start/stop fade envelope
    private var outputMuteTarget: Double = 1.0
    private var outputMuteCurrent: Double = 1.0
    private var fadeStep: Double = 1.0 / 720.0

    public init(sampleRate: Double = 48000.0, parameters: DSPParameters = .default) {
        self.sampleRate = max(sampleRate, 8000.0)
        self.parameters = parameters
        self.delayL = [Double](repeating: 0.0, count: Self.maxLookaheadSamples)
        self.delayR = [Double](repeating: 0.0, count: Self.maxLookaheadSamples)
        self.targetPreampLinear = pow(10.0, parameters.preampDB / 20.0)
        self.currentPreampLinear = self.targetPreampLinear
        updateTimeConstants()
        recomputeCoefficients()
    }

    public mutating func setSampleRate(_ newSampleRate: Double) {
        let clamped = max(newSampleRate, 8000.0)
        guard abs(clamped - sampleRate) > 0.5 else { return }
        sampleRate = clamped
        updateTimeConstants()
        recomputeCoefficients()
        resetState()
    }

    public mutating func updateParameters(_ newParameters: DSPParameters) {
        guard newParameters != parameters else { return }
        let wasEnabled = parameters.isEnabled
        parameters = newParameters
        targetPreampLinear = pow(10.0, newParameters.preampDB / 20.0)
        if !wasEnabled && newParameters.isEnabled {
            resetState()
            currentPreampLinear = targetPreampLinear
        }
        recomputeCoefficients()
    }

    public mutating func setOutputMuted(_ muted: Bool, immediate: Bool = false) {
        outputMuteTarget = muted ? 0.0 : 1.0
        if immediate {
            outputMuteCurrent = outputMuteTarget
        }
    }

    public mutating func resetState() {
        hpfFilter.reset()
        lowShelfFilter.reset()
        subPunchFilter.reset()
        antiMudFilter.reset()
        for i in 0..<Self.maxLookaheadSamples {
            delayL[i] = 0.0
            delayR[i] = 0.0
        }
        delayWriteIndex = 0
        limiterEnv = 0.0
        limiterHoldCounter = 0
        currentLimiterGain = 1.0
        bassEnergyLPF = 0.0
    }

    private mutating func updateTimeConstants() {
        // 3 ms lookahead, 15 ms peak hold, ~120 ms envelope release
        lookaheadSamples = min(Self.maxLookaheadSamples - 1, max(1, Int((0.003 * sampleRate).rounded())))
        holdSamples = max(1, Int((0.015 * sampleRate).rounded()))
        limiterReleaseCoeff = 1.0 - exp(-1.0 / (0.120 * sampleRate))
        // ~1.0 ms smooth gain attack (settles inside the 3 ms lookahead), ~100 ms gain release
        limiterGainAttackCoeff = 1.0 - exp(-1.0 / (0.0010 * sampleRate))
        limiterGainReleaseCoeff = 1.0 - exp(-1.0 / (0.100 * sampleRate))
        // ~120 Hz 1-pole low-pass for bass energy indicator
        bassEnergyLPFCoeff = 1.0 - exp(-2.0 * Double.pi * 120.0 / sampleRate)
        // ~15 ms linear ramp for click-free start/stop fade
        fadeStep = 1.0 / max(1.0, 0.015 * sampleRate)
    }

    private mutating func recomputeCoefficients() {
        hpfFilter.coefficients = BiquadCoefficients.highPass(
            sampleRate: sampleRate,
            frequency: parameters.hpfFrequencyHz,
            q: 0.7071067811865476
        )
        lowShelfFilter.coefficients = BiquadCoefficients.lowShelf(
            sampleRate: sampleRate,
            frequency: parameters.bassFrequencyHz,
            gainDB: parameters.bassGainDB,
            slope: 0.85
        )
        subPunchFilter.coefficients = BiquadCoefficients.peakingEQ(
            sampleRate: sampleRate,
            frequency: 55.0,
            gainDB: parameters.subPunchDB,
            q: 1.1
        )
        antiMudFilter.coefficients = BiquadCoefficients.peakingEQ(
            sampleRate: sampleRate,
            frequency: 260.0,
            gainDB: parameters.antiMudEnabled ? -2.5 : 0.0,
            q: 1.2
        )
    }

    @inline(__always)
    private static func softClip(_ x: Double) -> Double {
        let ax = abs(x)
        if ax <= 0.94 {
            return x
        }
        let kneeWidth = 0.045 // asymptotically caps at 0.985
        let compressed = 0.94 + kneeWidth * tanh((ax - 0.94) / kneeWidth)
        return x >= 0.0 ? compressed : -compressed
    }

    /// Processes a single stereo sample pair and updates per-buffer peak accumulators.
    @inline(__always)
    public mutating func processSample(
        left inL: Float,
        right inR: Float,
        inputPeakAccum: inout Double,
        outputPeakAccum: inout Double,
        bassEnergyAccum: inout Double,
        minGainApplied: inout Double
    ) -> (Float, Float) {
        var l = Double(inL)
        var r = Double(inR)

        if !l.isFinite || !r.isFinite {
            resetState()
            return (0.0, 0.0)
        }

        let inPeak = max(abs(l), abs(r))
        if inPeak > inputPeakAccum {
            inputPeakAccum = inPeak
        }

        // Advance click-free fade envelope
        if outputMuteCurrent < outputMuteTarget {
            outputMuteCurrent = min(outputMuteTarget, outputMuteCurrent + fadeStep)
        } else if outputMuteCurrent > outputMuteTarget {
            outputMuteCurrent = max(outputMuteTarget, outputMuteCurrent - fadeStep)
        }
        let fade = outputMuteCurrent

        if !parameters.isEnabled {
            if inPeak > outputPeakAccum {
                outputPeakAccum = inPeak
            }
            bassEnergyLPF += bassEnergyLPFCoeff * (0.5 * (l + r) - bassEnergyLPF)
            let b = abs(bassEnergyLPF)
            if b > bassEnergyAccum {
                bassEnergyAccum = b
            }
            if fade >= 1.0 {
                return (inL, inR)
            }
            return (Float(l * fade), Float(r * fade))
        }

        // 1. Sub-sonic HPF
        (l, r) = hpfFilter.process(left: l, right: r)
        // 2. Low-Shelf Bass Boost
        (l, r) = lowShelfFilter.process(left: l, right: r)
        // 3. Sub-Bass Punch (55 Hz)
        (l, r) = subPunchFilter.process(left: l, right: r)
        // 4. Optional Anti-Mud (260 Hz -2.5 dB)
        (l, r) = antiMudFilter.process(left: l, right: r)

        // 5. Smooth preamp gain
        currentPreampLinear += 0.002 * (targetPreampLinear - currentPreampLinear)
        l *= currentPreampLinear
        r *= currentPreampLinear

        // 6. Zero-alloc 3 ms lookahead + 15 ms hold brickwall limiter + safety soft clip
        if parameters.limiterEnabled {
            delayL[delayWriteIndex] = l
            delayR[delayWriteIndex] = r
            var readIndex = delayWriteIndex - lookaheadSamples
            if readIndex < 0 {
                readIndex += Self.maxLookaheadSamples
            }
            let dl = delayL[readIndex]
            let dr = delayR[readIndex]
            delayWriteIndex += 1
            if delayWriteIndex >= Self.maxLookaheadSamples {
                delayWriteIndex = 0
            }

            let level = max(abs(l), abs(r))
            if level >= limiterEnv {
                limiterEnv = level
                limiterHoldCounter = holdSamples
            } else if limiterHoldCounter > 0 {
                limiterHoldCounter -= 1
            } else {
                limiterEnv += limiterReleaseCoeff * (level - limiterEnv)
            }

            let targetGain = limiterEnv > Self.limiterCeiling
                ? min(1.0, Self.limiterCeiling / limiterEnv)
                : 1.0

            if targetGain < currentLimiterGain {
                currentLimiterGain += limiterGainAttackCoeff * (targetGain - currentLimiterGain)
            } else {
                currentLimiterGain += limiterGainReleaseCoeff * (targetGain - currentLimiterGain)
            }

            if currentLimiterGain < minGainApplied {
                minGainApplied = currentLimiterGain
            }

            l = Self.softClip(dl * currentLimiterGain)
            r = Self.softClip(dr * currentLimiterGain)
        }

        l *= fade
        r *= fade

        if !l.isFinite || !r.isFinite {
            resetState()
            return (0.0, 0.0)
        }

        let outPeak = max(abs(l), abs(r))
        if outPeak > outputPeakAccum {
            outputPeakAccum = outPeak
        }

        bassEnergyLPF += bassEnergyLPFCoeff * (0.5 * (l + r) - bassEnergyLPF)
        let bassMag = abs(bassEnergyLPF)
        if bassMag > bassEnergyAccum {
            bassEnergyAccum = bassMag
        }

        return (Float(l), Float(r))
    }

    /// Processes a contiguous block of non-interleaved stereo buffers and returns a MeterSnapshot.
    public mutating func processBuffer(
        leftIn: UnsafePointer<Float>,
        rightIn: UnsafePointer<Float>,
        leftOut: UnsafeMutablePointer<Float>,
        rightOut: UnsafeMutablePointer<Float>,
        frameCount: Int
    ) -> MeterSnapshot {
        var inPeak = 0.0
        var outPeak = 0.0
        var bassAccum = 0.0
        var minGain = 1.0

        for i in 0..<frameCount {
            let (ol, or) = processSample(
                left: leftIn[i],
                right: rightIn[i],
                inputPeakAccum: &inPeak,
                outputPeakAccum: &outPeak,
                bassEnergyAccum: &bassAccum,
                minGainApplied: &minGain
            )
            leftOut[i] = ol
            rightOut[i] = or
        }

        let grDB = minGain < 0.9999 ? Float(20.0 * log10(max(1e-6, minGain))) : 0.0
        return MeterSnapshot(
            outputPeak: Float(min(outPeak, 1.5)),
            bassEnergy: Float(min(bassAccum, 1.5)),
            gainReductionDB: grDB,
            isReceivingAudio: inPeak > 1e-5
        )
    }

    /// Computes combined analytical magnitude response (dB) of the EQ chain + preamp.
    public static func totalMagnitudeDB(
        atFrequency freq: Double,
        sampleRate: Double,
        parameters: DSPParameters
    ) -> Double {
        guard parameters.isEnabled else { return 0.0 }

        let hpf = BiquadCoefficients.highPass(
            sampleRate: sampleRate,
            frequency: parameters.hpfFrequencyHz,
            q: 0.7071067811865476
        )
        let lowShelf = BiquadCoefficients.lowShelf(
            sampleRate: sampleRate,
            frequency: parameters.bassFrequencyHz,
            gainDB: parameters.bassGainDB,
            slope: 0.85
        )
        let subPunch = BiquadCoefficients.peakingEQ(
            sampleRate: sampleRate,
            frequency: 55.0,
            gainDB: parameters.subPunchDB,
            q: 1.1
        )
        let antiMud = BiquadCoefficients.peakingEQ(
            sampleRate: sampleRate,
            frequency: 260.0,
            gainDB: parameters.antiMudEnabled ? -2.5 : 0.0,
            q: 1.2
        )

        return hpf.magnitudeDB(atFrequency: freq, sampleRate: sampleRate)
            + lowShelf.magnitudeDB(atFrequency: freq, sampleRate: sampleRate)
            + subPunch.magnitudeDB(atFrequency: freq, sampleRate: sampleRate)
            + antiMud.magnitudeDB(atFrequency: freq, sampleRate: sampleRate)
            + parameters.preampDB
    }
}

/// Lock-based non-blocking bridge between UI/control threads and the real-time Core Audio IOProc.
/// Audio thread uses `os_unfair_lock_trylock` exclusively so it never blocks.
public final class DSPBridge: @unchecked Sendable {
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock>

    // Shared state protected by lockPtr
    private var pendingParameters: DSPParameters
    private var pendingSampleRate: Double
    private var pendingInputBufferOffset: Int = 0
    private var parametersDirty: Bool = false
    private var sampleRateDirty: Bool = false
    private var pendingOutputMuted: Bool = false
    private var pendingMuteImmediate: Bool = false
    private var muteDirty: Bool = false
    private var latestMeters: MeterSnapshot = .zero

    // Audio-thread-owned state
    private var processor: BassDSPProcessor
    private var hardwareInputBufferOffset: Int = 0

    public init(sampleRate: Double = 48000.0, parameters: DSPParameters = .default) {
        self.lockPtr = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        self.lockPtr.initialize(to: os_unfair_lock())
        self.pendingParameters = parameters
        self.pendingSampleRate = sampleRate
        self.processor = BassDSPProcessor(sampleRate: sampleRate, parameters: parameters)
    }

    deinit {
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    public func updateParameters(_ parameters: DSPParameters) {
        os_unfair_lock_lock(lockPtr)
        pendingParameters = parameters
        parametersDirty = true
        os_unfair_lock_unlock(lockPtr)
    }

    public func configureAudioFormat(sampleRate: Double, hardwareInputBufferOffset: Int) {
        os_unfair_lock_lock(lockPtr)
        pendingSampleRate = sampleRate
        pendingInputBufferOffset = max(0, hardwareInputBufferOffset)
        sampleRateDirty = true
        os_unfair_lock_unlock(lockPtr)
    }

    public func setOutputMuted(_ muted: Bool, immediate: Bool = false) {
        os_unfair_lock_lock(lockPtr)
        pendingOutputMuted = muted
        pendingMuteImmediate = pendingMuteImmediate || immediate
        muteDirty = true
        os_unfair_lock_unlock(lockPtr)
    }

    public func readMeters() -> MeterSnapshot {
        os_unfair_lock_lock(lockPtr)
        let snapshot = latestMeters
        os_unfair_lock_unlock(lockPtr)
        return snapshot
    }

    public func resetMeters() {
        os_unfair_lock_lock(lockPtr)
        latestMeters = .zero
        os_unfair_lock_unlock(lockPtr)
    }

    /// Audio-thread entry point: wait-free sync via trylock, then zero-alloc stereo DSP.
    @inline(__always)
    public func currentInputBufferOffsetAndSync() -> Int {
        if os_unfair_lock_trylock(lockPtr) {
            if sampleRateDirty {
                processor.setSampleRate(pendingSampleRate)
                hardwareInputBufferOffset = pendingInputBufferOffset
                sampleRateDirty = false
            }
            if parametersDirty {
                processor.updateParameters(pendingParameters)
                parametersDirty = false
            }
            if muteDirty {
                processor.setOutputMuted(pendingOutputMuted, immediate: pendingMuteImmediate)
                pendingMuteImmediate = false
                muteDirty = false
            }
            os_unfair_lock_unlock(lockPtr)
        }
        return hardwareInputBufferOffset
    }

    @inline(__always)
    public func processSample(
        left: Float,
        right: Float,
        inputPeakAccum: inout Double,
        outputPeakAccum: inout Double,
        bassEnergyAccum: inout Double,
        minGainApplied: inout Double
    ) -> (Float, Float) {
        processor.processSample(
            left: left,
            right: right,
            inputPeakAccum: &inputPeakAccum,
            outputPeakAccum: &outputPeakAccum,
            bassEnergyAccum: &bassEnergyAccum,
            minGainApplied: &minGainApplied
        )
    }

    @inline(__always)
    public func publishMeters(
        inputPeak: Double,
        outputPeak: Double,
        bassEnergy: Double,
        minGainApplied: Double
    ) {
        let grDB = minGainApplied < 0.9999 ? Float(20.0 * log10(max(1e-6, minGainApplied))) : 0.0
        let snapshot = MeterSnapshot(
            outputPeak: Float(min(outputPeak, 1.5)),
            bassEnergy: Float(min(bassEnergy, 1.5)),
            gainReductionDB: grDB,
            isReceivingAudio: inputPeak > 1e-5
        )
        if os_unfair_lock_trylock(lockPtr) {
            latestMeters = snapshot
            os_unfair_lock_unlock(lockPtr)
        }
    }
}
